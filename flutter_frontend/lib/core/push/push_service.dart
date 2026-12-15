import 'dart:async' show StreamSubscription;
import 'dart:io' show Platform;

import 'package:dio/dio.dart';
import 'package:firebase_core/firebase_core.dart';
import 'package:firebase_messaging/firebase_messaging.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_local_notifications/flutter_local_notifications.dart';

/// Push notifications (Firebase Cloud Messaging).
///
/// Android and iOS (iOS needs GoogleService-Info.plist and an APNs key in
/// Firebase, or initialising throws — caught below). Every other platform
/// (Windows, web) is a silent no-op, and so is any failure — push is a
/// convenience and must never get in the way of signing in.
const _channel = AndroidNotificationChannel(
  'high_importance',
  'Alerts',
  description: 'Bookings, orders and housekeeping alerts',
  importance: Importance.high,
);

final _local = FlutterLocalNotificationsPlugin();

/// Runs in its own isolate when a data-only push arrives with the app closed.
/// Pushes the backend sends carry a `notification` block, which the system
/// shows by itself — so this only has to exist for Firebase to be happy.
@pragma('vm:entry-point')
Future<void> _onBackground(RemoteMessage message) async {
  await Firebase.initializeApp();
}

class PushService {
  static bool get _supported =>
      !kIsWeb && (Platform.isAndroid || Platform.isIOS);

  static bool _initialised = false;
  static String? _token;
  static StreamSubscription<String>? _refreshSub;

  /// Dashboard section key from a tapped notification (its `data.route`).
  /// DashboardShell opens it and sets this back to null.
  static final opened = ValueNotifier<String?>(null);

  static void _open(String? route) {
    if (route != null && route.isNotEmpty) opened.value = route;
  }

  /// Safe to call repeatedly; does the setup once, then re-registers the
  /// token with the server each time.
  static Future<void> start(Dio dio) async {
    if (!_supported) return;
    try {
      if (!_initialised) {
        _initialised = true;
        await Firebase.initializeApp(); // google-services.json / GoogleService-Info.plist
        FirebaseMessaging.onBackgroundMessage(_onBackground);
        await FirebaseMessaging.instance.requestPermission();

        // Tap on a system-drawn notification: app in background, or closed.
        FirebaseMessaging.onMessageOpenedApp.listen((m) => _open(m.data['route']));
        _open((await FirebaseMessaging.instance.getInitialMessage())?.data['route']);

        if (Platform.isIOS) {
          // iOS draws the banner itself, foreground included.
          await FirebaseMessaging.instance
              .setForegroundNotificationPresentationOptions(
                alert: true,
                badge: true,
                sound: true,
              );
        } else {
          await _local.initialize(
            settings: const InitializationSettings(
              android: AndroidInitializationSettings('@drawable/ic_notification'),
            ),
            // Tap on one we drew ourselves (it arrived while the app was open).
            onDidReceiveNotificationResponse: (r) => _open(r.payload),
          );
          final launch = await _local.getNotificationAppLaunchDetails();
          if (launch?.didNotificationLaunchApp ?? false) {
            _open(launch!.notificationResponse?.payload);
          }
          await _local
              .resolvePlatformSpecificImplementation<
                AndroidFlutterLocalNotificationsPlugin
              >()
              ?.createNotificationChannel(_channel);

          // Android doesn't draw a banner for a push that lands while the app is
          // open, so draw one ourselves.
          FirebaseMessaging.onMessage.listen((m) {
            if (Platform.isIOS) return;
            final n = m.notification;
            if (n == null) return;
            _local.show(
              id: n.hashCode,
              title: n.title,
              body: n.body,
              payload: m.data['route'],
              notificationDetails: NotificationDetails(
                android: AndroidNotificationDetails(
                  _channel.id,
                  _channel.name,
                  importance: Importance.high,
                  priority: Priority.high,
                ),
              ),
            );
          });
        }
      }

      if (Platform.isIOS) {
        // The FCM token can't be minted until iOS has handed over its APNs
        // token, which arrives a moment after permission is granted.
        for (var i = 0; i < 10; i++) {
          if (await FirebaseMessaging.instance.getAPNSToken() != null) break;
          await Future<void>.delayed(const Duration(seconds: 1));
        }
      }
      _token = await FirebaseMessaging.instance.getToken();
      if (_token != null) await _register(dio, _token!);
      _refreshSub ??= FirebaseMessaging.instance.onTokenRefresh.listen((t) {
        _token = t;
        _register(dio, t);
      });
    } catch (e) {
      debugPrint('push: start failed — $e');
    }
  }

  /// Sign-out: stop this phone receiving the account's alerts.
  static Future<void> stop(Dio dio) async {
    final token = _token;
    if (!_supported || token == null) return;
    try {
      await dio
          .delete('/me/device-token', data: {'token': token})
          .timeout(const Duration(seconds: 5));
    } catch (_) {}
  }

  static Future<void> _register(Dio dio, String token) async {
    try {
      await dio.post(
        '/me/device-token',
        data: {'token': token, 'platform': Platform.isIOS ? 'ios' : 'android'},
      );
    } catch (e) {
      debugPrint('push: register failed — $e');
    }
  }
}
