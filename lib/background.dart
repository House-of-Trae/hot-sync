import 'dart:ui';
import 'package:hotsync_device/hotsync_device.dart';
import 'package:package_info_plus/package_info_plus.dart';
import 'package:workmanager/workmanager.dart';
import 'api.dart';
import 'auth.dart';
import 'backup.dart';
import 'folders.dart';
import 'nextcloud.dart';

const backupTask = 'hotsync-daily-backup';

/// Runs in a background engine (no screen). Registered plugins (secure storage, AppAuth, hotsync_device) are there.
@pragma('vm:entry-point')
void callbackDispatcher() {
  Workmanager().executeTask((task, input) async {
    DartPluginRegistrant.ensureInitialized();
    try {
      await runBackupNow(budget: const Duration(minutes: 8));   // Android stops a worker after 10 min; folders resume next run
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
Future<Map<Category, CategoryResult>> runBackupNow({String appVersion = '', Duration budget = const Duration(minutes: 30)}) async {
  final acct = await BackupStore.nextcloud();
  final key = await BackupStore.key();
  final cats = await BackupStore.enabled();
  final folder = await BackupStore.folderName();
  if (acct == null || key == null || cats.isEmpty || folder == null) return {};
  final results = await BackupRunner(Nextcloud(acct), key, folder).run(cats);
  if (cats.contains(Category.folders)) {
    final dirs = await BackupStore.folders();
    if (dirs.isNotEmpty) {
      results[Category.folders] = await FolderBackup(Nextcloud(acct), key, folder, await HotsyncDevice.filesDir())
          .runAll(dirs, deadline: DateTime.now().add(budget));
    }
  }
  if (appVersion.isEmpty) { try { appVersion = (await PackageInfo.fromPlatform()).version; } catch (_) {} }
  final merged = {...await BackupStore.lastResults(), ...results};
  await BackupStore.setLastResults(merged);
  try {
    await Api(AuthService(), appVersion: appVersion).backupReport(results);
  } catch (_) {/* PN unreachable or signed out: the backup itself still happened; next run reports again */}
  return results;
}
