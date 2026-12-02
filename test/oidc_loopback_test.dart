import 'dart:convert';
import 'dart:io';
import 'package:cryptography/cryptography.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hot_sync/auth.dart';
import 'package:hot_sync/oidc.dart';

/// A tiny Keycloak: discovery + token endpoint. It checks PKCE for real (S256 of the verifier must equal the challenge
/// the browser was sent) and answers refreshes as told.
class MockKeycloak {
  late HttpServer server;
  String? challenge, redirectSeen;
  String refreshAnswer = 'ok';   // ok | invalid_grant | 500
  final requests = <Map<String, String>>[];
  String get issuer => 'http://127.0.0.1:${server.port}/realms/privatenexus';

  Future<void> start() async {
    server = await HttpServer.bind(InternetAddress.loopbackIPv4, 0);
    server.listen((req) async {
      final res = req.response..headers.contentType = ContentType.json;
      if (req.uri.path.endsWith('/.well-known/openid-configuration')) {
        res.write(jsonEncode({'authorization_endpoint': '$issuer/protocol/openid-connect/auth', 'token_endpoint': '$issuer/protocol/openid-connect/token'}));
      } else if (req.uri.path.endsWith('/token')) {
        final form = Uri.splitQueryString(await utf8.decodeStream(req));
        requests.add(form);
        if (form['grant_type'] == 'authorization_code') {
          final h = base64Url.encode((await Sha256().hash(ascii.encode(form['code_verifier'] ?? ''))).bytes).replaceAll('=', '');
          if (form['code'] != 'good-code' || h != challenge || form['redirect_uri'] != redirectSeen || form['client_id'] != 'hot-sync') {
            res.statusCode = 400; res.write(jsonEncode({'error': 'invalid_grant'}));
          } else {
            res.write(jsonEncode({'access_token': 'A1', 'expires_in': 300, 'refresh_token': 'R1', 'id_token': _jwt({'name': 'Tristian'})}));
          }
        } else if (refreshAnswer == 'ok') {
          res.write(jsonEncode({'access_token': 'A2', 'expires_in': 300, 'refresh_token': 'R2'}));
        } else if (refreshAnswer == '500') {
          res.statusCode = 500; res.write('{}');
        } else {
          res.statusCode = 400; res.write(jsonEncode({'error': refreshAnswer}));
        }
      } else {
        res.statusCode = 404;
      }
      await res.close();
    });
  }

  static String _jwt(Map c) => 'x.${base64Url.encode(utf8.encode(jsonEncode(c))).replaceAll('=', '')}.y';
}

/// The "browser": checks what the app asked Keycloak for, then follows the redirect like Keycloak would.
Future<bool> Function(Uri) browser(MockKeycloak kc, {String code = 'good-code', bool wrongState = false, String? error, bool favicon = false}) =>
    (Uri u) async {
      final q = u.queryParameters;
      expect(q['client_id'], 'hot-sync');
      expect(q['code_challenge_method'], 'S256');
      expect(q['prompt'], 'login');
      expect(q['scope'], contains('offline_access'));
      final redirect = Uri.parse(q['redirect_uri']!);
      expect(redirect.host, '127.0.0.1');
      expect(redirect.path, '/callback');
      kc.challenge = q['code_challenge']; kc.redirectSeen = q['redirect_uri'];
      () async {
        final c = HttpClient();
        if (favicon) { final r = await c.getUrl(redirect.replace(path: '/favicon.ico')); final s = await r.close(); expect(s.statusCode, 404); await s.drain(); }
        final back = redirect.replace(queryParameters: {
          'code': ?(error == null ? code : null), 'error': ?error, 'state': wrongState ? 'forged' : q['state']!});
        final r = await c.getUrl(back); final s = await r.close();
        expect(await utf8.decodeStream(s), contains('go back to HoT Sync'));
      }();
      return true;
    };

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  // flutter_test answers every real HTTP request with 400; this file talks to a real local server (the mock Keycloak).
  HttpOverrides.global = null;
  late MockKeycloak kc;
  setUp(() async { kc = MockKeycloak(); await kc.start(); FlutterSecureStorage.setMockInitialValues({}); });
  tearDown(() => kc.server.close(force: true));

  test('sign in: browser, loopback redirect, PKCE checked by Keycloak, tokens back', () async {
    final f = LoopbackFlow(issuer: kc.issuer, openBrowser: browser(kc, favicon: true));
    final t = await f.signIn();
    expect(t.access, 'A1');
    expect(t.refresh, 'R1');
    expect(t.expiry!.isAfter(DateTime.now()), true);
  });

  test('AuthService on the loopback flow: signed in, name kept, refresh works', () async {
    final a = AuthService(flow: LoopbackFlow(issuer: kc.issuer, openBrowser: browser(kc)));
    await a.signIn();
    expect(await a.isSignedIn, true);
    expect(await a.displayName, 'Tristian');
    expect(await a.accessToken(), 'A1');
  });

  test('a redirect with someone else\'s state is refused', () async {
    final f = LoopbackFlow(issuer: kc.issuer, openBrowser: browser(kc, wrongState: true));
    await expectLater(f.signIn(), throwsA(isA<OidcRejected>().having((e) => e.error, 'error', 'state_mismatch')));
    expect(kc.requests, isEmpty, reason: 'no code exchange');
  });

  test('cancelled in the browser: access_denied, nothing stored', () async {
    final a = AuthService(flow: LoopbackFlow(issuer: kc.issuer, openBrowser: browser(kc, error: 'access_denied')));
    await expectLater(a.signIn(), throwsA(isA<OidcRejected>()));
    expect(await a.isSignedIn, false);
  });

  test('a stolen code without the verifier is useless', () async {
    final f = LoopbackFlow(issuer: kc.issuer, openBrowser: browser(kc, code: 'stolen'));
    await expectLater(f.signIn(), throwsA(isA<OidcRejected>().having((e) => e.error, 'error', 'invalid_grant')));
  });

  test('nobody comes back: times out instead of waiting forever', () async {
    final f = LoopbackFlow(issuer: kc.issuer, openBrowser: (_) async => true, timeout: const Duration(milliseconds: 300));
    await expectLater(f.signIn(), throwsA(isA<OidcRejected>().having((e) => e.error, 'error', 'timeout')));
  });

  test('refresh: Keycloak says invalid_grant -> signed out; 500 or offline -> kept', () async {
    FlutterSecureStorage.setMockInitialValues({'refresh_token': 'R0', 'device_id': 'dev-1', 'bk_key': 'KEY'});
    await AuthService(flow: LoopbackFlow(issuer: kc.issuer)).signOutLocal();   // clear tokens shared from other tests
    FlutterSecureStorage.setMockInitialValues({'refresh_token': 'R0', 'device_id': 'dev-1', 'bk_key': 'KEY'});
    kc.refreshAnswer = '500';
    final a = AuthService(flow: LoopbackFlow(issuer: kc.issuer));
    await expectLater(a.accessToken(), throwsA(isA<AuthUnavailable>()));
    expect(await a.isSignedIn, true);
    final offline = AuthService(flow: LoopbackFlow(issuer: 'http://127.0.0.1:1/realms/x'));
    await expectLater(offline.accessToken(), throwsA(isA<AuthUnavailable>()));
    expect(await offline.isSignedIn, true);
    kc.refreshAnswer = 'invalid_grant';
    await expectLater(AuthService(flow: LoopbackFlow(issuer: kc.issuer)).accessToken(), throwsA(isA<SignedOut>()));
    const s = FlutterSecureStorage();
    expect(await s.read(key: 'refresh_token'), null);
    expect(await s.read(key: 'bk_key'), 'KEY');
    expect(await s.read(key: 'device_id'), 'dev-1');
  });

  test('refresh ok: new access token, rotated refresh token stored', () async {
    FlutterSecureStorage.setMockInitialValues({'refresh_token': 'R0', 'device_id': 'dev-1'});
    await AuthService(flow: LoopbackFlow(issuer: kc.issuer)).signOutLocal();
    FlutterSecureStorage.setMockInitialValues({'refresh_token': 'R0', 'device_id': 'dev-1'});
    final a = AuthService(flow: LoopbackFlow(issuer: kc.issuer));
    expect(await a.accessToken(), 'A2');
    expect(await const FlutterSecureStorage().read(key: 'refresh_token'), 'R2');
    expect(kc.requests.single['grant_type'], 'refresh_token');
    expect(kc.requests.single['refresh_token'], 'R0');
  });
}
