import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../data/db/app_database.dart';
import '../storage/token_storage.dart';

/// The session, in memory.
///
/// Secure storage is the source of truth on disk; this is the synchronous read
/// cache the interceptor uses, because an interceptor cannot await storage on
/// every request.
class TokenState {
  final String? token;
  final String? role;
  final String? name;
  final int? lodgeId;

  /// True until the first hydrate finishes, so the splash gate can tell
  /// "not signed in" apart from "not looked yet" — routing on the second as
  /// though it were the first bounces a signed-in user to the login screen.
  final bool isLoading;

  const TokenState({
    this.token,
    this.role,
    this.name,
    this.lodgeId,
    this.isLoading = true,
  });

  /// Both halves present and non-empty. Written out rather than as `!= null`
  /// checks: an empty string is not a session, and the blueprint's version of
  /// this getter let one through (§14.4).
  bool get isLoggedIn =>
      (token?.isNotEmpty ?? false) && (role?.isNotEmpty ?? false);

  TokenState copyWith({
    String? token,
    String? role,
    String? name,
    int? lodgeId,
    bool? isLoading,
    bool clearSession = false,
  }) {
    if (clearSession) {
      return const TokenState(isLoading: false);
    }
    return TokenState(
      token: token ?? this.token,
      role: role ?? this.role,
      name: name ?? this.name,
      lodgeId: lodgeId ?? this.lodgeId,
      isLoading: isLoading ?? this.isLoading,
    );
  }
}

class TokenNotifier extends StateNotifier<TokenState> {
  TokenNotifier() : super(const TokenState());

  /// Read the session back off disk at boot.
  Future<void> loadSession() async {
    // Secure storage can throw or hang on a device whose keystore is
    // unreadable (after a reinstall or restore). main() awaits this before
    // runApp, so an unguarded failure leaves the phone on a black screen —
    // fall back to signed-out instead.
    try {
      final stored = await TokenStorage.getSession().timeout(
        const Duration(seconds: 5),
      );
      if (stored == null) {
        state = const TokenState(isLoading: false);
        return;
      }
      final name = await TokenStorage.getValue('NAME');
      final lodgeId = await TokenStorage.getValue('LODGE_ID');
      state = TokenState(
        token: stored['token'],
        role: stored['role'],
        name: name,
        lodgeId: lodgeId == null ? null : int.tryParse(lodgeId),
        isLoading: false,
      );
    } catch (_) {
      state = const TokenState(isLoading: false);
    }
  }

  /// Keep the session that /auth/login just handed back.
  Future<void> saveSession({
    required String token,
    required String role,
    String? name,
    int? lodgeId,
    String? refreshToken,
  }) async {
    await TokenStorage.saveSession(token, role);
    if (refreshToken != null) {
      await TokenStorage.saveValue(TokenStorage.refreshKey, refreshToken);
    }
    if (name != null) await TokenStorage.saveValue('NAME', name);
    if (lodgeId != null) {
      await TokenStorage.saveValue('LODGE_ID', lodgeId.toString());
    }
    state = TokenState(
      token: token,
      role: role,
      name: name,
      lodgeId: lodgeId,
      isLoading: false,
    );
  }

  /// Sign out, or a session the server has stopped accepting.
  Future<void> clearSession() async {
    await TokenStorage.clear();
    // Guest names, phones and bills live in the cache; they leave with the
    // session. The outbox is untouched: queued writes are not this session's to
    // throw away (sign-out is blocked while any remain).
    try {
      await AppDatabase.clearCache();
    } catch (_) {}
    state = state.copyWith(clearSession: true);
  }

  /// Swap in a token /auth/refresh just renewed, leaving the rest of the
  /// session (role, name, lodge) untouched.
  Future<void> updateToken(String token) async {
    await TokenStorage.saveSession(token, state.role ?? '');
    state = state.copyWith(token: token);
  }
}

final tokenProvider = StateNotifierProvider<TokenNotifier, TokenState>(
  (ref) => TokenNotifier(),
);
