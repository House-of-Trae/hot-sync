import 'dart:async';
import 'dart:convert';
import 'package:flutter/services.dart';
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

  // 0.5.1: ONE refresh at a time for the whole app (all AuthService instances in this engine). flutter_appauth refuses
  // a second token call while one is running ("Concurrent operations detected"); 0.5.0 and older treated that refusal
  // as "session ended" and wiped the phone's storage -- sign-in AND the backup key + Nextcloud link (2026-11-28).
  static Future<String>? _refreshing;
  static String? _sharedToken;
  static DateTime? _sharedExpiry;

  /// A valid access token, refreshing it (with the offline token) when it is about to expire.
  Future<String> accessToken() async {
    bool fresh(DateTime? e) => e != null && e.isAfter(DateTime.now().add(const Duration(seconds: 30)));
    if (_accessToken != null && fresh(_accessExpiry)) return _accessToken!;
    if (_sharedToken != null && fresh(_sharedExpiry)) { _accessToken = _sharedToken; _accessExpiry = _sharedExpiry; return _accessToken!; }
    final t = await (_refreshing ??= _refresh().whenComplete(() => _refreshing = null));
    _accessToken = t; _accessExpiry = _sharedExpiry;
    return t;
  }

  Future<String> _refresh() async {
    final refresh = await _storage.read(key: _kRefresh);
    if (refresh == null) throw const SignedOut('Not signed in');
    try {
      final r = await _appAuth.token(TokenRequest(AppConfig.clientId, AppConfig.redirectUrl,
          issuer: AppConfig.issuer, refreshToken: refresh, scopes: AppConfig.scopes));
      await _store(r.accessToken, r.accessTokenExpirationDateTime, r.refreshToken ?? refresh, r.idToken);
      _sharedToken = r.accessToken; _sharedExpiry = r.accessTokenExpirationDateTime;
      return r.accessToken!;
    } on FlutterAppAuthPlatformException catch (e) {
      // Only Keycloak saying the sign-in is no longer valid ends it. Anything else (no network, a busy plugin) is a
      // passing problem: keep the sign-in and let the screen show an error.
      final err = e.platformErrorDetails.error;
      if (err == 'invalid_grant' || err == 'unauthorized_client' || err == 'invalid_client') {
        await signOutLocal();
        throw const SignedOut('Your session ended -- sign in again');
      }
      throw const AuthUnavailable();
    } on PlatformException {
      throw const AuthUnavailable();
    }
  }

  /// Ends the sign-in on this phone. Only the sign-in is removed: app lock, backup key, Nextcloud link, chosen folders
  /// and the device id stay ([forgetDevice] also drops the device id, e.g. after PN removed this device).
  Future<void> signOutLocal({bool forgetDevice = false}) async {
    _accessToken = null; _accessExpiry = null; _sharedToken = null; _sharedExpiry = null;
    for (final k in [_kRefresh, _kIdToken, _kName, if (forgetDevice) _kDevice]) { await _storage.delete(key: k); }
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

/// Sign-in couldn't be checked right now (offline, Keycloak unreachable). Not a sign-out.
class AuthUnavailable implements Exception {
  const AuthUnavailable();
  @override
  String toString() => 'Can\'t reach the sign-in server right now. Check the connection and try again.';
}

class SignedOut implements Exception {
  final String message;
  const SignedOut(this.message);
  @override
  String toString() => message;
}
