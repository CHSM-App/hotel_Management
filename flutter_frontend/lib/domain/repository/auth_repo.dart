import 'package:dio/dio.dart';

import '../models/me.dart';
import '../models/session.dart';

abstract class AuthRepository {
  Future<Session> login(Credentials credentials);
  Future<void> logout(String refreshToken);
  Future<void> forgotPassword({
    required String identifier,
    required String newPassword,
  });
  Future<Me> me();
  Future<Map<String, dynamic>> sendPasswordOtp(String currentPassword);
  Future<void> changePassword({
    required String currentPassword,
    required String newPassword,
    required String otp,
  });
  Future<Me> updateMyLodge(Map<String, dynamic> body);
  Future<Me> updateMyLodgeLogo(FormData form);
  Future<Me> removeMyLodgeLogo();
  Future<Me> updateMyLodgeHeroImage(FormData form);
  Future<Me> removeMyLodgeHeroImage();
}
