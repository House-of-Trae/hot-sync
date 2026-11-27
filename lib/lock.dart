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

  Future<bool> unlock({String reason = 'Unlock HoT Sync'}) async {
    try {
      if (!await _auth.isDeviceSupported()) return true;   // no screen lock set on the phone: nothing to ask
      return await _auth.authenticate(localizedReason: reason, persistAcrossBackgrounding: true);
    } catch (_) {
      return false;
    }
  }
}
