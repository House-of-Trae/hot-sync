import 'dart:io' show Platform;

/// What this build can do and how to talk about it. The phone-only features (backups + restore, the panic button,
/// background jobs) need Android; Windows gets the PrivateNexus side: Home, Services, Approvals, Updates, the app lock.
class Device {
  static bool get android => Platform.isAndroid;
  static bool get windows => Platform.isWindows;
  static bool get desktop => Platform.isWindows || Platform.isLinux || Platform.isMacOS;
  /// "phone" / "computer" in sentences.
  static String get noun => desktop ? 'computer' : 'phone';
  /// What the app lock asks for.
  static String get unlockWord => windows ? 'Windows Hello' : 'fingerprint';
  static String get lockSetting => windows ? 'Windows Hello' : 'Fingerprint / screen lock';
  static String get lockMissing => windows
      ? 'Set up Windows Hello (PIN, face or fingerprint) in Windows Settings → Accounts → Sign-in options first'
      : 'Set a screen lock in Android settings first';
  /// The platform PrivateNexus records for the device.
  static String get platform => Platform.isAndroid ? 'android' : Platform.isWindows ? 'windows' : Platform.isIOS ? 'ios'
      : Platform.isMacOS ? 'macos' : Platform.isLinux ? 'linux' : '';
}
