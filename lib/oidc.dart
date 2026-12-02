import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';
import 'package:cryptography/cryptography.dart';
import 'package:flutter/services.dart';
import 'package:flutter_appauth/flutter_appauth.dart';
import 'package:http/http.dart' as http;
import 'package:url_launcher/url_launcher.dart';
import 'config.dart';

/// What a sign-in or a refresh gives back.
class Tokens {
  const Tokens({this.access, this.expiry, this.refresh, this.idToken});
  final String? access, refresh, idToken;
  final DateTime? expiry;
}

/// Keycloak answered with an OAuth error (invalid_grant = the sign-in is over; access_denied = the user cancelled).
class OidcRejected implements Exception {
  const OidcRejected(this.error);
  final String error;
  @override
  String toString() => 'Sign-in refused ($error)';
}

/// The sign-in itself, per platform. Both are Authorization Code + PKCE in the system browser, so MFA and passkeys
/// work exactly as on the web. Passing problems (offline, Keycloak down) are [AuthUnavailableError]; Keycloak's own
/// refusals are [OidcRejected] -- the caller decides which of those end the sign-in.
abstract class OidcFlow {
  Future<Tokens> signIn();
  Future<Tokens> refresh(String refreshToken);
}

class AuthUnavailableError implements Exception {
  const AuthUnavailableError();
}

/// Android (and iOS): AppAuth, redirect back through the app's own scheme.
class AppAuthFlow implements OidcFlow {
  AppAuthFlow([FlutterAppAuth? appAuth]) : _appAuth = appAuth ?? const FlutterAppAuth();
  final FlutterAppAuth _appAuth;

  @override
  Future<Tokens> signIn() async {
    final r = await _appAuth.authorizeAndExchangeCode(AuthorizationTokenRequest(
      AppConfig.clientId, AppConfig.redirectUrl,
      issuer: AppConfig.issuer, scopes: AppConfig.scopes, promptValues: const ['login'],
    ));
    return Tokens(access: r.accessToken, expiry: r.accessTokenExpirationDateTime, refresh: r.refreshToken, idToken: r.idToken);
  }

  @override
  Future<Tokens> refresh(String refreshToken) async {
    try {
      final r = await _appAuth.token(TokenRequest(AppConfig.clientId, AppConfig.redirectUrl,
          issuer: AppConfig.issuer, refreshToken: refreshToken, scopes: AppConfig.scopes));
      return Tokens(access: r.accessToken, expiry: r.accessTokenExpirationDateTime, refresh: r.refreshToken, idToken: r.idToken);
    } on FlutterAppAuthPlatformException catch (e) {
      throw OidcRejected(e.platformErrorDetails.error ?? '');
    } on PlatformException {
      throw const AuthUnavailableError();
    }
  }
}

/// Windows (any desktop): RFC 8252 loopback redirect. The app listens on 127.0.0.1 on a random free port for exactly
/// one redirect, opens the system browser, and swaps the code for tokens itself. Keycloak's hot-sync client allows
/// http://127.0.0.1/callback on any port (and nothing else on 127.0.0.1); PKCE + state make an intercepted code useless.
class LoopbackFlow implements OidcFlow {
  LoopbackFlow({http.Client? client, Future<bool> Function(Uri)? openBrowser, this.timeout = const Duration(minutes: 5), String? issuer})
      : _http = client ?? http.Client(),
        _open = openBrowser ?? ((u) => launchUrl(u, mode: LaunchMode.externalApplication)),
        _issuer = issuer ?? AppConfig.issuer;

  final http.Client _http;
  final Future<bool> Function(Uri) _open;
  final Duration timeout;
  final String _issuer;
  Map<String, dynamic>? _discovery;
  static final _rnd = Random.secure();

  static String _random(int bytes) => base64Url.encode(List<int>.generate(bytes, (_) => _rnd.nextInt(256))).replaceAll('=', '');

  Future<Map<String, dynamic>> _endpoints() async {
    if (_discovery != null) return _discovery!;
    try {
      final r = await _http.get(Uri.parse('$_issuer/.well-known/openid-configuration')).timeout(const Duration(seconds: 20));
      if (r.statusCode != 200) throw const AuthUnavailableError();
      return _discovery = jsonDecode(r.body) as Map<String, dynamic>;
    } on AuthUnavailableError {
      rethrow;
    } catch (_) {
      throw const AuthUnavailableError();
    }
  }

  @override
  Future<Tokens> signIn() async {
    final ep = await _endpoints();
    final verifier = _random(48);
    final challenge = base64Url.encode((await Sha256().hash(ascii.encode(verifier))).bytes).replaceAll('=', '');
    final state = _random(16);
    final server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    final redirect = 'http://127.0.0.1:${server.port}/callback';
    try {
      final url = Uri.parse(ep['authorization_endpoint'] as String).replace(queryParameters: {
        'client_id': AppConfig.clientId, 'response_type': 'code', 'scope': AppConfig.scopes.join(' '),
        'redirect_uri': redirect, 'code_challenge': challenge, 'code_challenge_method': 'S256', 'state': state, 'prompt': 'login',
      });
      if (!await _open(url)) throw const AuthUnavailableError();
      final q = await _awaitRedirect(server).timeout(timeout, onTimeout: () => throw const OidcRejected('timeout'));
      if (q['state'] != state) throw const OidcRejected('state_mismatch');
      if (q['error'] != null) throw OidcRejected(q['error']!);
      final code = q['code'];
      if (code == null || code.isEmpty) throw const OidcRejected('no_code');
      return _token(ep, {'grant_type': 'authorization_code', 'code': code, 'redirect_uri': redirect,
                         'client_id': AppConfig.clientId, 'code_verifier': verifier});
    } finally {
      await server.close(force: true);
    }
  }

  /// The first request to /callback carries the answer; anything else (favicon, a scanner) gets a 404 and is ignored.
  Future<Map<String, String>> _awaitRedirect(HttpServer server) async {
    await for (final req in server) {
      if (req.uri.path != '/callback') { req.response.statusCode = 404; await req.response.close(); continue; }
      final q = req.uri.queryParameters;
      final ok = q['error'] == null;
      req.response.headers.contentType = ContentType.html;
      req.response.headers.set('Cache-Control', 'no-store');
      req.response.write('<!doctype html><meta charset="utf-8"><title>HoT Sync</title>'
          '<body style="font-family:Segoe UI,system-ui,sans-serif;background:#0F172A;color:#E2E8F0;display:grid;place-items:center;height:90vh">'
          '<div style="text-align:center"><h2>${ok ? 'Signed in' : 'Sign-in didn\'t finish'}</h2>'
          '<p style="color:#94A3B8">You can close this tab and go back to HoT Sync.</p></div>');
      await req.response.close();
      return q;
    }
    throw const OidcRejected('cancelled');
  }

  @override
  Future<Tokens> refresh(String refreshToken) async =>
      _token(await _endpoints(), {'grant_type': 'refresh_token', 'refresh_token': refreshToken,
                                  'client_id': AppConfig.clientId, 'scope': AppConfig.scopes.join(' ')});

  Future<Tokens> _token(Map<String, dynamic> ep, Map<String, String> form) async {
    http.Response r;
    try {
      r = await _http.post(Uri.parse(ep['token_endpoint'] as String), body: form).timeout(const Duration(seconds: 30));
    } catch (_) {
      throw const AuthUnavailableError();
    }
    Map<String, dynamic> b;
    try { b = jsonDecode(r.body) as Map<String, dynamic>; } catch (_) { throw const AuthUnavailableError(); }
    if (r.statusCode == 400 || r.statusCode == 401) throw OidcRejected((b['error'] ?? 'invalid_request').toString());
    if (r.statusCode != 200 || b['access_token'] == null) throw const AuthUnavailableError();
    final exp = b['expires_in'];
    return Tokens(access: b['access_token'] as String, refresh: b['refresh_token'] as String?, idToken: b['id_token'] as String?,
                  expiry: exp is num ? DateTime.now().add(Duration(seconds: exp.toInt())) : null);
  }
}
