import 'package:dio/dio.dart';
import 'package:flutter_riverpod/flutter_riverpod.dart';

import '../../core/network/dio_provider.dart';
import '../../core/network/token_provider.dart';
import '../../core/push/push_service.dart';
import '../../core/network/api_error_message.dart';
import '../../core/storage/token_storage.dart';
import '../../domain/models/me.dart';
import '../../domain/usecase/auth_usecase.dart';

class AuthState {
  final bool isLoading;
  final String? error;
  final Me? me;

  const AuthState({this.isLoading = false, this.error, this.me});

  AuthState copyWith({
    bool? isLoading,
    String? error,
    Me? me,
    bool clearError = false,
  }) => AuthState(
    isLoading: isLoading ?? this.isLoading,
    // Explicit rather than `error ?? this.error`, which can never clear one —
    // the blueprint flags this exact trap (§15.3).
    error: clearError ? null : (error ?? this.error),
    me: me ?? this.me,
  );
}

class AuthViewModel extends StateNotifier<AuthState> {
  final AuthUsecase usecase;
  final Ref ref;

  AuthViewModel(this.usecase, this.ref) : super(const AuthState());

  /// Sign in, and keep the session.
  Future<bool> login(String identifier, String password) async {
    if (state.isLoading) return false;
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final session = await usecase.login(identifier, password);
      await ref
          .read(tokenProvider.notifier)
          .saveSession(
            token: session.token,
            role: session.role,
            name: session.name,
            lodgeId: session.lodgeId,
            refreshToken: session.refreshToken,
          );
      state = state.copyWith(isLoading: false);
      return true;
    } catch (e) {
      state = state.copyWith(isLoading: false, error: _message(e));
      return false;
    }
  }

  /// Reset a password with no OTP — the same door the web login's "Forgot
  /// password?" link uses. Throws with [_message] on failure so the form can
  /// show it inline — this does not touch [state].
  Future<void> forgotPassword({
    required String identifier,
    required String newPassword,
  }) async {
    try {
      await usecase.forgotPassword(identifier: identifier, newPassword: newPassword);
    } catch (e) {
      throw _message(e);
    }
  }

  /// Load who is signed in and what the property is.
  Future<void> loadMe() async {
    state = state.copyWith(isLoading: true, clearError: true);
    try {
      final me = await usecase.me();
      state = state.copyWith(isLoading: false, me: me);
    } catch (e) {
      state = state.copyWith(isLoading: false, error: _message(e));
    }
  }

  Future<void> signOut() async {
    await PushService.stop(ref.read(dioProvider));
    // Best effort, and never allowed to hold up signing out: with no network
    // the phone still forgets the token, and the server's copy lapses unused.
    try {
      final refreshToken = await TokenStorage.getValue(TokenStorage.refreshKey);
      if (refreshToken != null) {
        await usecase.logout(refreshToken).timeout(const Duration(seconds: 5));
      }
    } catch (_) {}
    await ref.read(tokenProvider.notifier).clearSession();
    state = const AuthState();
  }

  /// Step 1 of a password change. Throws with [_message] on failure so the
  /// dialog can show it inline — this does not touch [state].
  Future<Map<String, dynamic>> sendPasswordOtp(String currentPassword) async {
    try {
      return await usecase.sendPasswordOtp(currentPassword);
    } catch (e) {
      throw _message(e);
    }
  }

  /// Step 2. Same error handling as [sendPasswordOtp].
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
    required String otp,
  }) async {
    try {
      await usecase.changePassword(
        currentPassword: currentPassword,
        newPassword: newPassword,
        otp: otp,
      );
    } catch (e) {
      throw _message(e);
    }
  }

  /// Owner-only edit of the property's own details. On success the lodge
  /// half of [state.me] is replaced with what the server saved.
  Future<void> updateMyLodge(Map<String, dynamic> body) async {
    try {
      final me = await usecase.updateMyLodge(body);
      state = state.copyWith(me: me);
    } catch (e) {
      throw _message(e);
    }
  }

  /// Owner-only: upload or replace the property's logo. On success the
  /// lodge half of [state.me] carries the new `logoUrl`.
  Future<void> updateMyLodgeLogo(FormData form) async {
    try {
      final me = await usecase.updateMyLodgeLogo(form);
      state = state.copyWith(me: me);
    } catch (e) {
      throw _message(e);
    }
  }

  /// Owner-only: drop the property's logo, and turn off printing it.
  Future<void> removeMyLodgeLogo() async {
    try {
      final me = await usecase.removeMyLodgeLogo();
      state = state.copyWith(me: me);
    } catch (e) {
      throw _message(e);
    }
  }

  Future<void> updateMyLodgeHeroImage(FormData form) async {
    try {
      state = state.copyWith(me: await usecase.updateMyLodgeHeroImage(form));
    } catch (e) {
      throw _message(e);
    }
  }

  Future<void> removeMyLodgeHeroImage() async {
    try {
      state = state.copyWith(me: await usecase.removeMyLodgeHeroImage());
    } catch (e) {
      throw _message(e);
    }
  }

  /// The server's own words where it sent any, because it says the useful
  /// thing — "That account is locked for 15 minutes" is worth far more to the
  /// desk than "Request failed with status code 429".
  String _message(Object e) => apiErrorMessage(e);
}
