// Integration test against a real Nextcloud (skipped unless HS_NC_SERVER/HS_NC_USER/HS_NC_PASS are set).
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:hot_sync/backup.dart';
import 'package:hot_sync/folders.dart';
import 'package:hot_sync/hsb.dart';
import 'package:hot_sync/nextcloud.dart';
import 'package:hot_sync/restore.dart';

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

  test('folders: first run sends all, second sends nothing, changes + deletes, hidden/fresh skipped, restore', () async {
    final nc = Nextcloud(NextcloudAccount(server!, env['HS_NC_USER']!, env['HS_NC_PASS']!));
    final key = Hsb.newKey();
    final tmp = Directory.systemTemp.createTempSync('hsf');
    final src = Directory('${tmp.path}/Download')..createSync();
    final old = DateTime.now().subtract(const Duration(hours: 1));
    void put(String rel, List<int> b, {DateTime? at}) {
      final f = File('${src.path}/$rel')..createSync(recursive: true)..writeAsBytesSync(b);
      f.setLastModifiedSync(at ?? old);
    }
    put('a.txt', utf8.encode('alpha'));
    put('sub/dir/b.pdf', List.generate(3 * Hsb.chunkSize + 5, (i) => i & 0xff));   // multi-chunk, streamed
    put('empty.bin', []);
    put('.thumbnails/x.jpg', [1, 2, 3]);                                            // hidden: never sent
    put('fresh.tmp', [9], at: DateTime.now());                                       // still being written: next run
    final spec = await FolderSpec.of(src.path);
    FolderBackup fb() => FolderBackup(nc, key, 'HoT Sync/e2e-test', '${tmp.path}/index');

    var r = await fb().runAll([spec]);
    expect(r.ok, true, reason: r.error);
    expect(r.items, 3); expect(r.note, contains('3 sent')); expect(r.note, contains('1 left'));
    r = await fb().runAll([spec]);
    expect(r.note, '1 left for the next run', reason: 'unchanged files are not sent again');

    put('a.txt', utf8.encode('alpha v2, longer'));
    File('${src.path}/empty.bin').deleteSync();
    File('${src.path}/fresh.tmp').setLastModifiedSync(old);
    r = await fb().runAll([spec]);
    expect(r.ok, true, reason: r.error);
    expect(r.note, '2 sent'); expect(r.items, 3);   // a.txt changed + fresh.tmp settled; empty.bin marked deleted

    // Lost index (new phone, same code): rebuilt from the remote manifest, nothing re-sent.
    Directory('${tmp.path}/index').deleteSync(recursive: true);
    r = await fb().runAll([spec]);
    expect(r.note, 'up to date');

    // Nextcloud never sees names; download everything for the Python restore tool.
    final base = fb().base(spec);
    final names = await nc.list(base);
    expect(names, contains('manifest.json.hsb'));
    expect(names.where((n) => n.contains('a.txt') || n.contains('b.pdf')), isEmpty);
    final out = Directory('build/folder_restore')..createSync(recursive: true);
    if (out.existsSync()) { out.deleteSync(recursive: true); out.createSync(recursive: true); }
    File('${out.path}/code.txt').writeAsStringSync(Hsb.recoveryCode(key));
    final dl = Directory('${out.path}/download')..createSync();
    File('${dl.path}/manifest.json.hsb').writeAsBytesSync(await nc.get('$base/manifest.json.hsb'));
    final man = jsonDecode(utf8.decode(await Hsb.decrypt(key, await nc.get('$base/manifest.json.hsb')))) as Map;
    for (final m in (man['files'] as Map).values) {
      final n = (m as Map)['n'] as String;
      final f = File('${dl.path}/${n.substring(0, 2)}/$n.hsb')..createSync(recursive: true);
      try { f.writeAsBytesSync(await nc.get('$base/${n.substring(0, 2)}/$n.hsb')); } catch (_) { f.deleteSync(); }
    }
    Directory('${out.path}/expected').createSync();
    for (final rel in ['a.txt', 'sub/dir/b.pdf', 'fresh.tmp']) {
      File('${out.path}/expected/$rel')..createSync(recursive: true)..writeAsBytesSync(File('${src.path}/$rel').readAsBytesSync());
    }
    await nc.delete('HoT Sync');
    tmp.deleteSync(recursive: true);
  }, skip: server == null ? 'no Nextcloud credentials' : false);

  test('restore: finds the phone, newest snapshots, refuses the wrong code, rebuilds a folder', () async {
    final nc = Nextcloud(NextcloudAccount(server!, env['HS_NC_USER']!, env['HS_NC_PASS']!));
    final key = Hsb.newKey();
    const dev = 'HoT Sync/Old Pixel-1a2b3c4d';
    final runner = BackupRunner(nc, key, dev);
    final apps = Uint8List.fromList(utf8.encode(jsonEncode({'format': 'hotsync-apps-1', 'apps': [{'package': 'org.example', 'label': 'Ex'}]})));
    await runner.backup(Category.apps, data: (apps, 1), now: DateTime.utc(2026, 11, 27, 3));
    await runner.backup(Category.apps, data: (apps, 1), now: DateTime.utc(2026, 11, 28, 3));
    final tmp = Directory.systemTemp.createTempSync('hsr');
    final src = Directory('${tmp.path}/Documents')..createSync();
    final old = DateTime.now().subtract(const Duration(hours: 1));
    final big = List.generate(2 * Hsb.chunkSize + 11, (i) => (i * 7) & 0xff);
    File('${src.path}/tax/2025.pdf')..createSync(recursive: true)..writeAsBytesSync(big)..setLastModifiedSync(old);
    File('${src.path}/note.txt')..writeAsStringSync('keep me')..setLastModifiedSync(old);
    final spec = await FolderSpec.of(src.path);
    expect((await FolderBackup(nc, key, dev, '${tmp.path}/idx').runAll([spec])).ok, true);

    final r = Restorer(nc, key);
    expect(await r.devices(), contains('Old Pixel-1a2b3c4d'));
    final set = await r.load('Old Pixel-1a2b3c4d');
    expect(set.label, 'Old Pixel');
    expect(set.latest[Category.apps], '2026-11-28_0300Z.json.hsb');
    expect(set.folders.single['label'], 'Documents');
    await expectLater(Restorer(nc, Hsb.newKey()).load('Old Pixel-1a2b3c4d'), throwsA(isA<WrongCode>()));

    // New phone: the folder is empty except one different file in the way.
    final dst = Directory('${tmp.path}/new/Documents')..createSync(recursive: true);
    File('${dst.path}/note.txt').writeAsStringSync('a different note on the new phone');
    var out = await r.folder(set, set.folders.single, into: dst.path);
    expect(out.ok, true, reason: out.text);
    expect(File('${dst.path}/tax/2025.pdf').readAsBytesSync(), big);
    expect(File('${dst.path}/tax/2025.pdf').lastModifiedSync().millisecondsSinceEpoch ~/ 1000, old.millisecondsSinceEpoch ~/ 1000);   // file times: whole seconds
    expect(File('${dst.path}/note.txt').readAsStringSync(), 'a different note on the new phone', reason: 'never overwritten');
    expect(File('${dst.path}/note (HoT Sync).txt').readAsStringSync(), 'keep me');
    out = await r.folder(set, set.folders.single, into: dst.path);
    expect(out.text, contains('0 restored'), reason: 'a second restore adds nothing');
    await nc.delete('HoT Sync');
    tmp.deleteSync(recursive: true);
  }, skip: server == null ? 'no Nextcloud credentials' : false);
}