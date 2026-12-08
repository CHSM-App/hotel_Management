import 'dart:io' show Platform;

import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import 'widgets/compact_date_picker.dart';
import 'core/network/dio_provider.dart';
import 'core/network/token_provider.dart';
import 'core/push/push_service.dart';
import 'core/offline/offline_controllers.dart';
import 'core/update/updater.dart';
import 'data/db/app_database.dart';
import 'screens/login_screen.dart';
import 'screens/shell/dashboard_shell.dart';
import 'screens/splash_screen.dart';
import 'screens/theme.dart';

/// Lets a screen know when it's been covered by a pushed route and later
/// uncovered again — the tape chart uses this to snap back to today the
/// moment the desk returns from booking a room or opening a stay, rather
/// than leaving it wherever a pushed screen found it.
final routeObserver = RouteObserver<ModalRoute<void>>();

Future<void> main() async {
  WidgetsFlutterBinding.ensureInitialized();
  trackTapsForDatePickers();
  AppDatabase.init();

  // The session is read off disk before the first frame, and the warmed
  // container is handed to the tree.
  //
  // The blueprint's version builds a throwaway ProviderContainer here and then
  // lets ProviderScope build its own, so the work is discarded and only appears
  // to have happened because the splash screen loads the session a second time
  // (§14.1). UncontrolledProviderScope is the fix, and it means there is no
  // second load and no frame of "signed out" before a signed-in user's shell.
  final container = ProviderContainer();
  await container.read(tokenProvider.notifier).loadSession();

  // Keeps the offline data fresh and sends what was saved offline, for the
  // life of the app.
  container.read(offlineControllerProvider);

  runApp(
    UncontrolledProviderScope(
      container: container,
      child: const FrontDeskApp(),
    ),
  );

  // The launch check lives on the splash screen. This only covers a desk left
  // open for days. Windows only; silent on any failure (see checkForUpdate).
  if (Platform.isWindows) startPeriodicUpdateCheck();
}

class FrontDeskApp extends StatelessWidget {
  const FrontDeskApp({super.key});

  @override
  Widget build(BuildContext context) {
    return MaterialApp(
      title: 'Checkin Karo',
      debugShowCheckedModeBanner: false,
      theme: AppTheme.light,
      themeMode: ThemeMode.light,
      scrollBehavior: _AppScrollBehavior(),
      navigatorKey: navigatorKey,
      navigatorObservers: [routeObserver],
      // Layouts are tuned against the platform's default text scale. Left
      // unclamped, a desk's own accessibility font-size setting can grow
      // past what a card or button was measured for and overflow it —
      // clamping keeps every screen legible without ever breaking layout.
      builder: (context, child) => MediaQuery(
        data: MediaQuery.of(context).copyWith(
          textScaler: MediaQuery.textScalerOf(
            context,
          ).clamp(minScaleFactor: 0.9, maxScaleFactor: 1.3),
        ),
        // From a tablet up a toast is a 420 px floating card, not a bar
        // stretched across the whole window; a phone keeps its own.
        child: AppTheme.isPhone(context)
            ? child!
            : Theme(
                data: Theme.of(context).copyWith(
                  snackBarTheme: const SnackBarThemeData(
                    behavior: SnackBarBehavior.floating,
                    width: 420,
                  ),
                ),
                child: child!,
              ),
      ),
      home: SplashScreen(next: (_) => const AuthGate()),
    );
  }
}

/// Lets a mouse drag scroll the same way a finger or a trackpad does.
///
/// Flutter's own default leaves the mouse out of `dragDevices` — a plain
/// click-and-drag on a scroll view does nothing with it, only the wheel
/// does. That is invisible on a phone, but on the desktop and web builds
/// this app also ships it meant the tape chart's own horizontal drag never
/// even started: not a bug in the chart's own paging logic, just a gesture
/// Flutter was never told to recognise.
class _AppScrollBehavior extends MaterialScrollBehavior {
  // (Scrollbars on desktop come from MaterialScrollBehavior itself.)

  @override
  Set<PointerDeviceKind> get dragDevices => {
    PointerDeviceKind.touch,
    PointerDeviceKind.mouse,
    PointerDeviceKind.trackpad,
    PointerDeviceKind.stylus,
  };
}

/// Which app to show: the login screen, or the signed-in one.
///
/// Declarative rather than a splash screen that navigates. The session is the
/// single fact that decides this, so it is watched and the tree follows it —
/// which also means an expired session drops the desk back to login on its own,
/// with no navigator plumbing in the interceptor that noticed.
class AuthGate extends ConsumerWidget {
  const AuthGate({super.key});

  @override
  Widget build(BuildContext context, WidgetRef ref) {
    final session = ref.watch(tokenProvider);

    // Push is tied to the signed-in user, so it starts on sign-in (including a
    // session restored from disk) and is torn down by signOut().
    ref.listen<TokenState>(tokenProvider, (prev, next) {
      if (next.isLoggedIn && !(prev?.isLoggedIn ?? false)) {
        PushService.start(ref.read(dioProvider));
      }
    });
    if (session.isLoggedIn) {
      WidgetsBinding.instance.addPostFrameCallback(
        (_) => PushService.start(ref.read(dioProvider)),
      );
    }

    // Only true before the first read of disk finishes. Routing on "no session
    // yet" as though it were "no session" would bounce a signed-in user to the
    // login screen for a frame.
    if (session.isLoading) {
      return const Scaffold(
        body: Center(child: CircularProgressIndicator()),
      );
    }

    return session.isLoggedIn ? const DashboardShell() : const LoginScreen();
  }
}
