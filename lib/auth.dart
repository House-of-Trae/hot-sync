import 'dart:convert';
import 'package:flutter_appauth/flutter_appauth.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'config.dart';

/// Sign-in with Keycloak (Authorization Code + PKCE via the system browser, so MFA/passkeys work exactly as on the web).
/// The refresh (offline) token and the device id live in Android Keystore-backed secure storage, never in plain prefs.
class AuthService {
  AuthService({FlutterAppAuth? appAuth, FlutterSecureStorage? storage})
      : _appAuth = appAuth ?? const FlutterAppAuth(),
        _storage = storage ?? const FlutterSecureStorage(aOptions: AndroidOptions());   // v11 default: Keystore-wrapped AES-GCM

  final FlutterAppAuth _appAuth;
  final FlutterSecureStorage _storage;
  String? _accessToken;
  DateTime? _accessExpiry;

  static const _kRefresh = 'refresh_token', _kIdToken = 'id_token', _kDevice = 'device_id', _kName = 'display_name';

  Future<bool> get isSignedIn async => (await _storage.read(key: _kRefresh)) != null;
  Future<String?> get deviceId => _storage.read(key: _kDevice);
  Future<void> setDeviceId(String id) => _storage.write(key: _kDevice, value: id);
  Future<String?> get displayName => _storage.read(key: _kName);
  // App lock on by default; only off when the user switched it off (after proving it is them).
  Future<bool> get lockEnabled async => (await _storage.read(key: 'lock_enabled')) != 'false';
  Future<void> setLockEnabled(bool on) => _storage.write(key: 'lock_enabled', value: on ? 'true' : 'false');

  Future<void> signIn() async {
    final r = await _appAuth.authorizeAndExchangeCode(AuthorizationTokenRequest(
      AppConfig.clientId, AppConfig.redirectUrl,
      issuer: AppConfig.issuer, scopes: AppConfig.scopes, promptValues: const ['login'],
    ));
    await _store(r.accessToken, r.accessTokenExpirationDateTime, r.refreshToken, r.idToken);
    final claims = _claims(r.idToken);
    await _storage.write(key: _kName, value: (claims['name'] ?? claims['preferred_username'] ?? '').toString());
  }

  /// A valid access token, refreshing it (with the offline token) when it is about to expire.
  Future<String> accessToken() async {
    if (_accessToken != null && _accessExpiry != null && _accessExpiry!.isAfter(DateTime.now().add(const Duration(seconds: 30)))) {
      return _accessToken!;
    }
    final refresh = await _storage.read(key: _kRefresh);
    if (refresh == null) throw const SignedOut('Not signed in');
    try {
      final r = await _appAuth.token(TokenRequest(AppConfig.clientId, AppConfig.redirectUrl,
          issuer: AppConfig.issuer, refreshToken: refresh, scopes: AppConfig.scopes));
      await _store(r.accessToken, r.accessTokenExpirationDateTime, r.refreshToken ?? refresh, r.idToken);
      return _accessToken!;
    } catch (_) {
      await signOutLocal();
      throw const SignedOut('Your session ended -- sign in again');
    }
  }

  Future<void> signOutLocal() async {
    _accessToken = null; _accessExpiry = null;
    await _storage.deleteAll();
  }

  Future<void> _store(String? access, DateTime? expiry, String? refresh, String? idToken) async {
    _accessToken = access; _accessExpiry = expiry;
    if (refresh != null) await _storage.write(key: _kRefresh, value: refresh);
    if (idToken != null) await _storage.write(key: _kIdToken, value: idToken);
  }

  static Map<String, dynamic> _claims(String? jwt) {
    if (jwt == null) return {};
    final parts = jwt.split('.');
    if (parts.length != 3) return {};
    return jsonDecode(utf8.decode(base64Url.decode(base64Url.normalize(parts[1])))) as Map<String, dynamic>;
  }
}

class SignedOut implements Exception {
  final String message;
  const SignedOut(this.message);
  @override
  String toString() => message;
}
