import 'dart:async';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';

/// HoT Sync 0.6.0: the panic button. A panic app (Ripple from F-Droid, or any PanicKit trigger) that the user connected
/// in Settings starts HoT Sync's responder; the native side (PanicResponderActivity) checks it is that app and leaves a
/// flag; [PanicService.run] does the rest -- before the app lock, so a panic never waits for a fingerprint.
///
/// Rehearsal (the default until the user arms it): PrivateNexus sends a TEST alert, nothing changes.
/// Live: PrivateNexus alerts at SMS priority, raises Lockdown (Hard) and removes this phone; then the app wipes its
/// sign-in, the device id and the Nextcloud link -- and the backup key only if its recovery code was confirmed (so a
/// panic can never make the phone's backups unrecoverable). If PrivateNexus can't be reached after three tries, the
/// phone is wiped anyway: protecting a seized phone comes first.
enum PanicMode { rehearsal, live }

class PanicOutcome {
  final bool test, reached, alert, lockdown, revoked, wiped;
  final String? lockdownNote, error;
  const PanicOutcome({required this.test, required this.reached, this.alert = false, this.lockdown = false, this.revoked = false,
      this.wiped = false, this.lockdownNote, this.error});

  /// Plain sentences for the screen shown afterwards.
  List<String> lines() => [
        if (test) ...[
          reached ? (alert ? 'Test alert sent. Nothing was changed.' : 'PrivateNexus answered, but the test alert could not be sent.')
                  : 'PrivateNexus could not be reached: ${error ?? 'no connection'}.',
        ] else ...[
          reached ? (alert ? 'Alert sent.' : 'The alert could not be sent.') : 'PrivateNexus could not be reached: ${error ?? 'no connection'}. No alert was sent.',
          if (reached) lockdown ? 'Lockdown raised to Hard.' : 'Lockdown not raised${lockdownNote != null ? ': $lockdownNote' : ''}.',
          if (reached) revoked ? 'This phone was removed from PrivateNexus.' : 'This phone could not be removed on the server.',
          if (wiped) 'This app is signed out and its keys are gone from the phone.',
        ],
      ];
}

class PanicDeps {
  /// Calls POST /api/mobile/panic; returns the server's JSON.
  final Future<Map<String, dynamic>> Function({required bool test}) call;
  final Future<void> Function() wipeSignIn, wipeNextcloud, wipeBackupKey;
  final Future<bool> Function() backupCodeConfirmed;
  final Duration timeout;
  final int attempts;
  const PanicDeps({required this.call, required this.wipeSignIn, required this.wipeNextcloud, required this.wipeBackupKey,
      required this.backupCodeConfirmed, this.timeout = const Duration(seconds: 10), this.attempts = 3});
}

class PanicService {
  PanicService(this.deps, {FlutterSecureStorage? storage}) : _s = storage ?? const FlutterSecureStorage();
  final PanicDeps deps;
  final FlutterSecureStorage _s;

  Future<PanicMode> mode() async => (await _s.read(key: 'panic_mode')) == 'live' ? PanicMode.live : PanicMode.rehearsal;
  Future<void> setMode(PanicMode m) => _s.write(key: 'panic_mode', value: m.name);

  /// [test] forces a rehearsal (the Test button); otherwise the stored mode decides.
  Future<PanicOutcome> run({bool? test}) async {
    final rehearsal = test ?? (await mode()) == PanicMode.rehearsal;
    Map<String, dynamic>? body;
    String? error;
    for (var i = 0; i < deps.attempts && body == null; i++) {
      try {
        body = await deps.call(test: rehearsal).timeout(deps.timeout);
      } catch (e) {
        error = e is TimeoutException ? 'no answer within ${deps.timeout.inSeconds} s' : e.toString();
        if (i + 1 < deps.attempts) await Future<void>.delayed(const Duration(seconds: 2));
      }
    }
    final alert = (body?['alert'] as Map?)?['ok'] == true;
    final lock = body?['lockdown'] as Map?;
    if (rehearsal) return PanicOutcome(test: true, reached: body != null, alert: alert, error: error);
    // Live: wipe whatever the server said -- each step on its own, so one failing can't leave the rest behind.
    var wiped = true;
    Future<void> step(Future<void> Function() f) async { try { await f(); } catch (_) { wiped = false; } }
    await step(deps.wipeSignIn);
    await step(deps.wipeNextcloud);
    if (await deps.backupCodeConfirmed().catchError((_) => false)) await step(deps.wipeBackupKey);
    return PanicOutcome(test: false, reached: body != null, alert: alert, lockdown: lock?['ok'] == true,
        lockdownNote: lock?['error']?.toString(), revoked: body?['revoked'] == true, wiped: wiped, error: error);
  }
}
