import 'dart:io';
import 'package:flutter_test/flutter_test.dart';
import 'package:hot_sync/lock.dart';
import 'package:hot_sync/nextcloud.dart';
import 'package:local_auth/local_auth.dart';
import 'package:local_auth_platform_interface/local_auth_platform_interface.dart' show AuthMessages;

class FakeAuth extends LocalAuthentication {
  int prompts = 0;
  bool persisted = false;
  @override
  Future<bool> isDeviceSupported() async => true;
  @override
  Future<bool> stopAuthentication() async => true;
  @override
  Future<bool> authenticate({required String localizedReason, Iterable<AuthMessages> authMessages = const <AuthMessages>[],
      bool biometricOnly = false, bool sensitiveTransaction = true, bool persistAcrossBackgrounding = false}) async {
    prompts++; persisted = persistAcrossBackgrounding;
    await Future.delayed(const Duration(milliseconds: 30));
    return true;
  }
}

void main() {
  test('the prompt\'s own pause/resume is recognised (no prompt loop), and it survives the pause', () async {
    final f = FakeAuth();
    final lock = AppLock(auth: f);
    expect(lock.promptActive, false);
    final p = lock.unlock();
    expect(lock.promptActive, true);                    // during the prompt
    expect(await lock.unlock(), false);                 // a second prompt while one shows is refused
    expect(await p, true);
    expect(lock.promptActive, true, reason: 'the resume that follows the prompt is still "ours"');
    expect(f.prompts, 1);
    expect(f.persisted, true);
    await Future.delayed(const Duration(milliseconds: 2100));
    expect(lock.promptActive, false);
  });

  test('retry: passing network problems are retried, real errors are not', () async {
    var n = 0;
    expect(await Nextcloud.retry(() async { if (++n < 3) throw const SocketException('reset'); return 'ok'; }), 'ok');
    expect(n, 3);
    n = 0;
    expect(await Nextcloud.retry(() async { if (++n < 2) throw Exception('Nextcloud upload failed (HTTP 503)'); return 'ok'; }), 'ok');
    for (final code in ['401', '404', '415', '507']) {   // auth, missing, virus/antivirus down, quota full: retrying won't help
      n = 0;
      await expectLater(Nextcloud.retry(() async { n++; throw Exception('Nextcloud upload failed (HTTP $code)'); }), throwsA(anything));
      expect(n, 1, reason: code);
    }
  }, timeout: const Timeout(Duration(seconds: 30)));
}
