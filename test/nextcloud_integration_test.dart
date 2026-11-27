// Integration test against a real Nextcloud (skipped unless HS_NC_SERVER/HS_NC_USER/HS_NC_PASS are set).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:hot_sync/backup.dart';
import 'package:hot_sync/hsb.dart';
import 'package:hot_sync/nextcloud.dart';

void main() {
  final env = Platform.environment;
  final server = env['HS_NC_SERVER'];
  test('backup snapshots: upload, prune to keep, download, decrypt', () async {
    final nc = Nextcloud(NextcloudAccount(server!, env['HS_NC_USER']!, env['HS_NC_PASS']!));
    final key = Hsb.newKey();
    final runner = BackupRunner(nc, key, 'HoT Sync/e2e-test', keep: 2);
    final payload = Uint8List.fromList(utf8.encode(jsonEncode({'format': 'hotsync-messages-1', 'sms': [{'address': '+44700', 'body': 'hello'}]})));
    final t0 = DateTime.utc(2026, 11, 27, 10);
    for (var i = 0; i < 3; i++) {
      final r = await runner.backup(Category.sms, data: (payload, 1), now: t0.add(Duration(minutes: i)));
      expect(r.ok, true, reason: r.error);
    }
    final files = (await nc.list('HoT Sync/e2e-test/sms'))..sort();
    expect(files, ['2026-11-27_1001Z.json.hsb', '2026-11-27_1002Z.json.hsb']);
    final back = await Hsb.decrypt(key, await nc.get('HoT Sync/e2e-test/sms/${files.last}'));
    expect(back, payload);
    await nc.delete('HoT Sync');
  }, skip: server == null ? 'no Nextcloud credentials' : false);
}
