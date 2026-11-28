import 'package:local_auth/local_auth.dart';

/// App lock: fingerprint/face, or the phone's own PIN/pattern as fallback. Asked on start and after 2 minutes away.
class AppLock {
  AppLock({LocalAuthentication? auth}) : _auth = auth ?? LocalAuthentication();
  final LocalAuthentication _auth;
  DateTime? _backgroundedAt;
  static const grace = Duration(minutes: 2);

  void backgrounded() => _backgroundedAt = DateTime.now();
  bool needsUnlockOnResume() => _backgroundedAt != null && DateTime.now().difference(_backgroundedAt!) > grace;

  /// Does this phone have a fingerprint/face or screen lock the app can use?
  Future<bool> available() async {
    try { return await _auth.isDeviceSupported(); } catch (_) { return false; }
  }

  bool _busy = false;

  /// 0.3.1: a prompt left over from before an app restart (update, Android killing the app) made every later prompt fail
  /// with "authentication in progress" until the app was force-closed. Now: one prompt at a time, any stale one is
  /// cancelled first, and prompts don't persist across backgrounding.
  Future<bool> unlock({String reason = 'Unlock HoT Sync'}) async {
    if (_busy) return false;
    _busy = true;
    try {
      if (!await _auth.isDeviceSupported()) return true;   // no screen lock set on the phone: nothing to ask
      try { await _auth.stopAuthentication(); } catch (_) {}
      return await _auth.authenticate(localizedReason: reason, persistAcrossBackgrounding: false);
    } catch (_) {
      return false;
    } finally {
      _busy = false;
    }
  }
}
