import 'dart:ui';
import 'package:workmanager/workmanager.dart';
import 'api.dart';
import 'auth.dart';
import 'backup.dart';
import 'nextcloud.dart';

const backupTask = 'hotsync-daily-backup';

/// Runs in a background engine (no screen). Registered plugins (secure storage, AppAuth, hotsync_device) are there.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, input) async {
    DartPluginRegistrant.ensureInitialized();
    try {
      await runBackupNow();
      return true;
    } catch (_) {
      return false;   // WorkManager retries later with back-off
    }
  });
}

/// Daily, only on Wi-Fi (unmetered) and while charging (Mr. Byrne 2026-11-27).
Future<void> scheduleDailyBackup() async {
  await Workmanager().initialize(callbackDispatcher);
  await Workmanager().registerPeriodicTask(backupTask, backupTask,
      frequency: const Duration(hours: 24),
      constraints: Constraints(networkType: NetworkType.unmetered, requiresCharging: true),
      existingWorkPolicy: ExistingPeriodicWorkPolicy.update);
}

Future<void> cancelDailyBackup() async {
  await Workmanager().initialize(callbackDispatcher);
  await Workmanager().cancelByUniqueName(backupTask);
}

/// One backup run (foreground "Back up now" or the daily job). Returns the per-category results.
Future<Map<Category, CategoryResult>> runBackupNow({String appVersion = ''}) async {
  final acct = await BackupStore.nextcloud();
  final key = await BackupStore.key();
  final cats = await BackupStore.enabled();
  final folder = await BackupStore.folderName();
  if (acct == null || key == null || cats.isEmpty || folder == null) return {};
  final results = await BackupRunner(Nextcloud(acct), key, folder).run(cats);
  final merged = {...await BackupStore.lastResults(), ...results};
  await BackupStore.setLastResults(merged);
  try {
    await Api(AuthService(), appVersion: appVersion).backupReport(results);
  } catch (_) {/* PN unreachable or signed out: the backup itself still happened; next run reports again */}
  return results;
}
