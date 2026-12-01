import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../constant.dart';
import '../storage/token_storage.dart';
import 'device_headers.dart';
import 'token_provider.dart';

/// Attaches the session to every request. When the 8-hour token has expired,
/// trades the refresh token for a new one and sends the request again; the
/// session is dropped only when the server says it is over. No network, a
/// server error or a rate limit leaves the user signed in.
class TokenInterceptor extends Interceptor {
  final Ref ref;

  // Bare Dio, no interceptors: a renewal or a retry that came back through this
  // one would loop on its own 401.
  final Dio _bareDio;

  /// The renewal in flight. Requests that expire together share it.
  Future<bool>? _renewing;

  TokenInterceptor({required this.ref, Dio? bareDio})
    : _bareDio = bareDio ?? Dio(BaseOptions(baseUrl: baseUrl));

  @override
  Future<void> onRequest(
    RequestOptions options,
    RequestInterceptorHandler handler,
  ) async {
    options.headers.addAll(await DeviceHeaders.get());
    final token = ref.read(tokenProvider).token;
    if (token != null && token.isNotEmpty) {
      options.headers['Authorization'] = 'Bearer $token';
    }
    handler.next(options);
  }

  /// True with a new token in place; false when the server will not renew this
  /// session. Anything else throws, and must not sign the user out.
  Future<bool> _renew() async {
    final refreshToken = await TokenStorage.getValue(TokenStorage.refreshKey);
    if (refreshToken == null) return false;
    try {
      final res = await _bareDio.post(
        '/auth/refresh',
        data: {'refreshToken': refreshToken},
      );
      final token = (res.data as Map)['token'] as String;
      // Signed out while this was in the air: do not bring the session back.
      if (!ref.read(tokenProvider).isLoggedIn) return false;
      await ref.read(tokenProvider.notifier).updateToken(token);
      return true;
    } on DioException catch (e) {
      if (e.response?.statusCode == 401) return false;
      rethrow;
    }
  }

  @override
  void onError(DioException err, ErrorInterceptorHandler handler) async {
    if (err.response?.statusCode != 401) return handler.next(err);

    // Not every 401 is an expired session, and the difference matters:
    //
    //   /auth   — signing in with the wrong password is a 401, and belongs on
    //             the login form as an error. Clearing the session here would
    //             be answering a failed sign-in by signing the user out.
    //   /public — a guest mistyping the food PIN from their check-in slip is
    //             also a 401, and they have no staff session to lose.
    //
    // The web client draws exactly this line (lib/api.js), and the two have to
    // agree or the same request behaves differently on phone and desk.
    final path = err.requestOptions.path;
    if (path.startsWith('/auth') || path.startsWith('/public')) {
      return handler.next(err);
    }

    // Nothing to have expired.
    if (!ref.read(tokenProvider).isLoggedIn) return handler.next(err);

    final bool renewed;
    try {
      renewed = await (_renewing ??= _renew().whenComplete(() => _renewing = null));
    } catch (_) {
      return handler.next(err);
    }

    if (renewed) {
      final request = err.requestOptions;
      request.headers['Authorization'] = 'Bearer ${ref.read(tokenProvider).token}';
      try {
        // A sent FormData is spent; an upload needs a copy to go again.
        final data = request.data;
        if (data is FormData) request.data = data.clone();
        return handler.resolve(await _bareDio.fetch<dynamic>(request));
      } on DioException catch (e) {
        if (e.response?.statusCode != 401) return handler.next(e);
      } catch (_) {
        return handler.next(err);
      }
    }

    // Cleared, not navigated. The app shell watches tokenProvider and shows the
    // login screen the moment the session goes, so there is no global navigator
    // key and no BuildContext needed down here — the blueprint recommends this
    // over its own navigatorKey approach in §15.6.
    await ref.read(tokenProvider.notifier).clearSession();
    return handler.next(err);
  }
}
