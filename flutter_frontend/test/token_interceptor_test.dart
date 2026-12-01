import 'dart:convert';
import 'dart:typed_data';

import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:checkin_karo/core/network/interceptor.dart';
import 'package:checkin_karo/core/network/token_provider.dart';

/// Answers 401 to the old token and 200 to the new one. [refreshStatus] is what
/// /auth/refresh says; null means there is no network.
class _Server implements HttpClientAdapter {
  int? refreshStatus = 200;
  int refreshes = 0;

  @override
  Future<ResponseBody> fetch(
    RequestOptions options,
    Stream<Uint8List>? requestStream,
    Future<void>? cancelFuture,
  ) async {
    await requestStream?.drain<void>();
    ResponseBody reply(int status, Map<String, dynamic> body) => ResponseBody.fromString(
      jsonEncode(body),
      status,
      headers: {
        Headers.contentTypeHeader: [Headers.jsonContentType],
      },
    );
    if (options.path == '/auth/refresh') {
      refreshes++;
      if (refreshStatus == null) {
        throw DioException.connectionError(requestOptions: options, reason: 'offline');
      }
      return reply(refreshStatus!, {'token': 'new'});
    }
    return options.headers['Authorization'] == 'Bearer new'
        ? reply(200, {'ok': true})
        : reply(401, {});
  }

  @override
  void close({bool force = false}) {}
}

final _interceptor = Provider.family<TokenInterceptor, Dio>(
  (ref, bare) => TokenInterceptor(ref: ref, bareDio: bare),
);

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();

  late _Server server;
  late ProviderContainer container;
  late Dio dio;

  Future<void> signIn({String? refreshToken = 'long-lived'}) =>
      container.read(tokenProvider.notifier).saveSession(
        token: 'old',
        role: 'RECEPTION',
        refreshToken: refreshToken,
      );

  setUp(() {
    FlutterSecureStorage.setMockInitialValues({});
    server = _Server();
    container = ProviderContainer();
    final bare = Dio(BaseOptions(baseUrl: 'http://test'))..httpClientAdapter = server;
    dio = Dio(BaseOptions(baseUrl: 'http://test'))..httpClientAdapter = server;
    dio.interceptors.add(container.read(_interceptor(bare)));
  });

  tearDown(() => container.dispose());

  bool signedIn() => container.read(tokenProvider).isLoggedIn;

  test('an expired token is renewed and the request sent again', () async {
    await signIn();
    final res = await dio.get<dynamic>('/bookings');
    expect(res.statusCode, 200);
    expect(container.read(tokenProvider).token, 'new');
  });

  test('requests that expire together share one renewal', () async {
    await signIn();
    final all = await Future.wait([for (var i = 0; i < 4; i++) dio.get<dynamic>('/rooms')]);
    expect(all.map((r) => r.statusCode), everyElement(200));
    expect(server.refreshes, 1);
  });

  test('an upload can be sent again', () async {
    await signIn();
    final form = FormData.fromMap({
      'photo': MultipartFile.fromBytes([1, 2, 3], filename: 'a.jpg'),
    });
    final res = await dio.post<dynamic>('/bookings/1/ids', data: form);
    expect(res.statusCode, 200);
  });

  test('no network or a server error keeps the user signed in', () async {
    for (final status in [null, 429, 500]) {
      server.refreshStatus = status;
      await signIn();
      await expectLater(dio.get<dynamic>('/rooms'), throwsA(isA<DioException>()));
      expect(signedIn(), isTrue, reason: 'refresh status $status');
    }
  });

  test('a refused refresh signs out', () async {
    server.refreshStatus = 401;
    await signIn();
    await expectLater(dio.get<dynamic>('/rooms'), throwsA(isA<DioException>()));
    expect(signedIn(), isFalse);
  });

  test('without a refresh token a 401 signs out, as in a browser', () async {
    await signIn(refreshToken: null);
    await expectLater(dio.get<dynamic>('/rooms'), throwsA(isA<DioException>()));
    expect(signedIn(), isFalse);
    expect(server.refreshes, 0);
  });
}
