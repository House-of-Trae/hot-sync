import 'dart:async';
import 'package:flutter_test/flutter_test.dart';
import 'package:hot_sync/panic.dart';

/// 0.6.0: the panic flow with the server and the wipe steps faked.
void main() {
  late List<String> calls;
  PanicDeps deps({Future<Map<String, dynamic>> Function(bool test)? server, bool codeOk = true, int attempts = 3}) => PanicDeps(
        call: ({required bool test}) { calls.add('call:$test'); return server != null ? server(test) : Future.value(<String, dynamic>{}); },
        wipeSignIn: () async => calls.add('wipe:signin'),
        wipeNextcloud: () async => calls.add('wipe:nextcloud'),
        wipeBackupKey: () async => calls.add('wipe:key'),
        backupCodeConfirmed: () async => codeOk,
        timeout: const Duration(milliseconds: 200),
        attempts: attempts,
      );
  setUp(() => calls = []);

  test('live: server alerts, locks down, revokes; the app wipes sign-in, Nextcloud and the key', () async {
    final o = await PanicService(deps(server: (_) async => {'ok': true, 'alert': {'ok': true}, 'lockdown': {'ok': true, 'tier': 'hard'}, 'revoked': true}))
        .run(test: false);
    expect(calls, ['call:false', 'wipe:signin', 'wipe:nextcloud', 'wipe:key']);
    expect([o.alert, o.lockdown, o.revoked, o.wiped], [true, true, true, true]);
    expect(o.lines(), contains('Lockdown raised to Hard.'));
  });

  test('the backup key stays when its recovery code was never confirmed', () async {
    await PanicService(deps(server: (_) async => {'alert': {'ok': true}}, codeOk: false)).run(test: false);
    expect(calls.contains('wipe:key'), isFalse);
    expect(calls, contains('wipe:signin'));
  });

  test('server unreachable: three tries, then the phone is wiped anyway, and the screen says no alert went', () async {
    final o = await PanicService(deps(server: (_) => Completer<Map<String, dynamic>>().future)).run(test: false);
    expect(calls.where((c) => c.startsWith('call')).length, 3);
    expect(calls, containsAll(['wipe:signin', 'wipe:nextcloud']));
    expect(o.reached, isFalse);
    expect(o.lines().first, contains('No alert was sent'));
  }, timeout: const Timeout(Duration(seconds: 20)));

  test('not an admin: lockdown refused, reason shown', () async {
    final o = await PanicService(deps(server: (_) async => {'alert': {'ok': true}, 'lockdown': {'ok': false, 'error': 'Lockdown needs the admin role'}, 'revoked': true}))
        .run(test: false);
    expect(o.lockdown, isFalse);
    expect(o.lines(), contains('Lockdown not raised: Lockdown needs the admin role.'));
  });

  test('rehearsal: a test call only, nothing wiped', () async {
    final o = await PanicService(deps(server: (t) async => {'test': t, 'alert': {'ok': true}})).run(test: true);
    expect(calls, ['call:true']);
    expect(o.test, isTrue);
    expect(o.lines(), ['Test alert sent. Nothing was changed.']);
  });
}
