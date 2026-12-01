import 'json.dart';

/// What POST /auth/login hands back.
///
/// An 8-hour token and, for the installed app, the long-lived one that
/// TokenInterceptor trades for a new token when it expires.
class Session {
  final String token;
  final String role;
  final String? name;
  final int? lodgeId;

  /// Null in a browser, which is signed out after 8 hours like the web app.
  final String? refreshToken;

  const Session({
    required this.token,
    required this.role,
    this.name,
    this.lodgeId,
    this.refreshToken,
  });

  factory Session.fromJson(Map<String, dynamic> json) => Session(
    token: json['token']?.toString() ?? '',
    role: json['role']?.toString() ?? '',
    name: asStringOrNull(json['name']),
    // lodges.id is a BIGINT, so this arrives as "1" rather than 1. Casting it
    // to num threw on a login that had already succeeded — see json.dart.
    lodgeId: asIntOrNull(json['lodgeId']),
    refreshToken: asStringOrNull(json['refreshToken']),
  );
}

/// The credentials POST /auth/login takes. `identifier` is an email or a phone
/// number — the server matches either, so the field is deliberately not called
/// "email".
class Credentials {
  final String identifier;
  final String password;

  const Credentials({required this.identifier, required this.password});

  Map<String, dynamic> toJson() => {
    'identifier': identifier,
    'password': password,
  };
}
