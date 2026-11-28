import 'package:flutter/services.dart';
import 'package:flutter_appauth/flutter_appauth.dart';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hot_sync/auth.dart';

/// Fake AppAuth: like the real Android plugin, refuses a second token call while one is running.
class FakeAppAuth extends FlutterAppAuth {
  FakeAppAuth(this.respond);
  Future<TokenResponse> Function() respond;
  int calls = 0;
  bool busy = false;
  @override
  Future<TokenResponse> token(TokenRequest request) async {
    if (busy) throw PlatformException(code: 'token_failed', message: 'Concurrent operations detected: token, token');
    busy = true; calls++;
    try { await Future.delayed(const Duration(milliseconds: 50)); return await respond(); } finally { busy = false; }
  }
}

TokenResponse ok() => TokenResponse('access-${DateTime.now().microsecondsSinceEpoch}', 'refresh-2',
    DateTime.now().add(const Duration(minutes: 5)), null, 'Bearer', null, null);

FlutterAppAuthPlatformException kc(String error) => FlutterAppAuthPlatformException(code: 'token_failed',
    platformErrorDetails: FlutterAppAuthPlatformErrorDetails(error: error));

void main() {
  TestWidgetsFlutterBinding.ensureInitialized();
  const base = {'refresh_token': 'refresh-1', 'device_id': 'dev-1', 'bk_key': 'KEY', 'bk_nc': 'NC', 'lock_enabled': 'true'};
  setUp(() => FlutterSecureStorage.setMockInitialValues(Map.of(base)));

  test('ten screens asking at once = one refresh, nobody signed out', () async {
    final fake = FakeAppAuth(() async => ok());
    final a = AuthService(appAuth: fake), b = AuthService(appAuth: fake);
    final tokens = await Future.wait([for (var i = 0; i < 10; i++) (i.isEven ? a : b).accessToken()]);
    expect(fake.calls, 1);
    expect(tokens.toSet().length, 1);
    expect(await a.isSignedIn, true);
  });

  test('no network: sign-in AND backup settings kept, error says so', () async {
    await AuthService(appAuth: FakeAppAuth(() async => ok())).signOutLocal();   // clear the shared token from the last test
    FlutterSecureStorage.setMockInitialValues(Map.of(base));
    final a = AuthService(appAuth: FakeAppAuth(() async => throw kc('network_error')));
    await expectLater(a.accessToken(), throwsA(isA<AuthUnavailable>()));
    expect(await a.isSignedIn, true);
    const s = FlutterSecureStorage();
    expect(await s.read(key: 'bk_key'), 'KEY');
  });

  test('Keycloak says the sign-in is over: only the sign-in goes, backups + device stay', () async {
    final a = AuthService(appAuth: FakeAppAuth(() async => throw kc('invalid_grant')));
    await expectLater(a.accessToken(), throwsA(isA<SignedOut>()));
    expect(await a.isSignedIn, false);
    const s = FlutterSecureStorage();
    expect(await s.read(key: 'bk_key'), 'KEY');
    expect(await s.read(key: 'bk_nc'), 'NC');
    expect(await s.read(key: 'device_id'), 'dev-1');
    expect(await s.read(key: 'lock_enabled'), 'true');
  });

  test('device removed in PN: device id goes too, backups stay', () async {
    final a = AuthService(appAuth: FakeAppAuth(() async => ok()));
    await a.signOutLocal(forgetDevice: true);
    const s = FlutterSecureStorage();
    expect(await s.read(key: 'device_id'), isNull);
    expect(await s.read(key: 'bk_key'), 'KEY');
  });
}
