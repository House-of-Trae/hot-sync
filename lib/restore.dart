import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';
import 'package:hotsync_device/hotsync_device.dart';
import 'backup.dart';
import 'hsb.dart';
import 'nextcloud.dart';

/// Phase 3 (2026-11-28): restore a phone's backups (from any phone of this user) onto this phone.
/// Reads Nextcloud `HoT Sync/<phone>/...` with the recovery code; never changes or deletes anything there.
const snapshotCats = [Category.sms, Category.calls, Category.contacts, Category.calendar, Category.apps];

class BackupSet {
  final String device;                      // folder name under "HoT Sync"
  final Map<Category, String> latest;        // category -> newest snapshot file name
  final List<Map<String, dynamic>> folders;  // decrypted folder manifests
  BackupSet(this.device, this.latest, this.folders);
  String get label => device.replaceFirst(RegExp(r'-[0-9a-f]{8}$'), '');
  DateTime? get newest {
    final ts = latest.values.map(stampTime).whereType<DateTime>().toList()..sort();
    return ts.isEmpty ? null : ts.last;
  }
}

DateTime? stampTime(String name) {
  final m = RegExp(r'^(\d{4})-(\d\d)-(\d\d)_(\d\d)(\d\d)Z').firstMatch(name);
  return m == null ? null : DateTime.utc(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!), int.parse(m[4]!), int.parse(m[5]!)).toLocal();
}

class RestoreOutcome {
  final bool ok;
  final String text;
  RestoreOutcome(this.ok, this.text);
}

class Restorer {
  Restorer(this.nc, this.key, {this.root = 'HoT Sync'});
  final Nextcloud nc;
  final List<int> key;
  final String root;

  Future<List<String>> devices() async => (await nc.listDirs(root))..sort();

  /// Newest snapshot per category + folder manifests. Throws [WrongCode] when the code doesn't open these backups.
  Future<BackupSet> load(String device) async {
    final base = '$root/$device';
    final latest = <Category, String>{};
    for (final c in snapshotCats) {
      final files = (await nc.list('$base/${c.name}')).where((n) => n.endsWith('.${c.ext}.hsb')).toList()..sort();
      if (files.isNotEmpty) latest[c] = files.last;
    }
    final folders = <Map<String, dynamic>>[];
    for (final id in await nc.listDirs('$base/folders')) {
      try {
        folders.add(jsonDecode(utf8.decode(await Hsb.decrypt(key, await nc.get('$base/folders/$id/manifest.json.hsb')))) as Map<String, dynamic>);
      } catch (_) {
        throw WrongCode();
      }
    }
    // Prove the code against the smallest snapshot when there were no folders to prove it.
    if (folders.isEmpty && latest.isNotEmpty) {
      final c = latest.containsKey(Category.apps) ? Category.apps : latest.keys.first;
      try { await snapshot(device, c, latest[c]!); } catch (_) { throw WrongCode(); }
    }
    return BackupSet(device, latest, folders);
  }

  Future<Uint8List> snapshot(String device, Category c, String name) async =>
      Hsb.decrypt(key, await nc.get('$root/$device/${c.name}/$name'));

  // ---- per category ----
  Future<RestoreOutcome> messages(BackupSet b) async {
    final j = jsonDecode(utf8.decode(await snapshot(b.device, Category.sms, b.latest[Category.sms]!))) as Map;
    final sms = (j['sms'] as List).cast<Map>();
    final mms = (j['mms'] as List? ?? []).length;
    final r = await HotsyncDevice.insertSms(sms.map(_smsRow).toList());
    return RestoreOutcome(true, '${r['inserted']} messages restored, ${r['skipped']} already there'
        '${mms > 0 ? '; $mms MMS not restored (only their text was backed up)' : ''}');
  }

  static Map _smsRow(Map m) => {for (final k in ['address', 'body', 'date', 'date_sent', 'read', 'type', 'status', 'subject', 'locked', 'service_center']) if (m[k] != null) k: m[k]};

  Future<RestoreOutcome> calls(BackupSet b) async {
    final j = jsonDecode(utf8.decode(await snapshot(b.device, Category.calls, b.latest[Category.calls]!))) as Map;
    final r = await HotsyncDevice.insertCalls((j['calls'] as List).cast<Map>());
    return RestoreOutcome(true, '${r['inserted']} calls restored, ${r['skipped']} already there');
  }

  Future<RestoreOutcome> calendar(BackupSet b) async {
    final events = parseIcs(utf8.decode(await snapshot(b.device, Category.calendar, b.latest[Category.calendar]!)));
    final r = await HotsyncDevice.insertEvents(events);
    return RestoreOutcome(true, '${r['inserted']} events restored to the calendar "${r['calendar']}", ${r['skipped']} already there');
  }

  /// Writes the contacts to app-private storage and opens the Contacts app's import screen.
  Future<RestoreOutcome> contacts(BackupSet b) async {
    final vcf = await snapshot(b.device, Category.contacts, b.latest[Category.contacts]!);
    final dir = Directory('${await HotsyncDevice.filesDir()}/restore')..createSync(recursive: true);
    for (final f in dir.listSync()) { if (f is File) f.deleteSync(); }
    const name = 'contacts.vcf';
    File('${dir.path}/$name').writeAsBytesSync(vcf);
    final n = RegExp('BEGIN:VCARD').allMatches(utf8.decode(vcf, allowMalformed: true)).length;
    await HotsyncDevice.openVcf(name);
    return RestoreOutcome(true, '$n contacts handed to your Contacts app. Choose the account to save them to there.');
  }

  /// Apps from the backup that aren't on this phone (label + package), for "Get" buttons.
  Future<List<Map>> missingApps(BackupSet b) async {
    final j = jsonDecode(utf8.decode(await snapshot(b.device, Category.apps, b.latest[Category.apps]!))) as Map;
    final apps = (j['apps'] as List).cast<Map>().where((a) => a['package'] != 'net.privatenexus.hotsync').toList();
    final have = await HotsyncDevice.installed(apps.map((a) => '${a['package']}').toList());
    return apps.where((a) => !have.contains(a['package'])).toList();
  }

  /// Folder files back to where they were. Same size already there = skipped; different file there = kept, the
  /// restored one is written next to it as "name (HoT Sync).ext". Files deleted before the backup are left out.
  Future<RestoreOutcome> folder(BackupSet b, Map<String, dynamic> man, {String? into, void Function(int done, int total)? progress}) async {
    final base = '$root/${b.device}/folders/${man['id']}';
    final target = into ?? man['path'] as String;
    final files = (man['files'] as Map).cast<String, dynamic>().entries.where((e) => (e.value as Map)['deleted'] == null).toList();
    var done = 0, written = 0, same = 0, renamed = 0, failed = 0;
    for (final e in files) {
      final rel = e.key; final m = e.value as Map;
      if (rel.startsWith('/') || rel.split('/').contains('..')) { failed++; continue; }
      var out = File('$target/$rel');
      try {
        if (out.existsSync()) {
          if (out.lengthSync() == m['size']) { same++; continue; }
          final dot = rel.lastIndexOf('.');
          final alt = dot > rel.lastIndexOf('/') ? '${rel.substring(0, dot)} (HoT Sync)${rel.substring(dot)}' : '$rel (HoT Sync)';
          out = File('$target/$alt');
          if (out.existsSync() && out.lengthSync() == m['size']) { same++; continue; }   // kept beside it on an earlier restore
          renamed++;
        }
        out.parent.createSync(recursive: true);
        final n = m['n'] as String;
        final got = await Hsb.decryptToFile(key, await nc.getStream('$base/${n.substring(0, 2)}/$n.hsb'), out);
        if (got != m['size']) { out.deleteSync(); throw const FormatException('size mismatch'); }
        out.setLastModifiedSync(DateTime.fromMillisecondsSinceEpoch(m['mtime'] as int));
        written++;
      } catch (_) {
        failed++;
      } finally {
        progress?.call(++done, files.length);
      }
    }
    return RestoreOutcome(failed == 0, '${man['label']}: $written restored${same > 0 ? ', $same already there' : ''}'
        '${renamed > 0 ? ', $renamed kept beside a different file' : ''}${failed > 0 ? ', $failed failed' : ''}');
  }
}

class WrongCode implements Exception {
  @override
  String toString() => 'That recovery code doesn\'t open these backups.';
}

/// Parses the iCalendar HoT Sync writes (Kotlin calendarIcs) into rows for HotsyncDevice.insertEvents.
List<Map> parseIcs(String ics) {
  String un(String v) => v.replaceAllMapped(RegExp(r'\\([\;,nN])'), (m) => m[1] == 'n' || m[1] == 'N' ? '\n' : m[1]!);
  int? t(String v) {
    final m = RegExp(r'^(\d{4})(\d\d)(\d\d)(?:T(\d\d)(\d\d)(\d\d)Z?)?$').firstMatch(v.trim());
    if (m == null) return null;
    return DateTime.utc(int.parse(m[1]!), int.parse(m[2]!), int.parse(m[3]!), int.parse(m[4] ?? '0'), int.parse(m[5] ?? '0'), int.parse(m[6] ?? '0')).millisecondsSinceEpoch;
  }
  final out = <Map>[];
  Map<String, dynamic>? e;
  for (final raw in ics.split(RegExp(r'\r?\n'))) {
    if (raw == 'BEGIN:VEVENT') { e = {}; continue; }
    if (raw == 'END:VEVENT') {
      if (e != null && e['start'] != null) {
        if (e['end'] != null && e['rrule'] != null) {   // Android wants DURATION (not DTEND) for repeating events
          final s = (e['end'] as int) - (e['start'] as int);
          e['duration'] = e['allDay'] == true ? 'P${(s / 86400000).round()}D' : 'P${s ~/ 1000}S';
          e.remove('end');
        }
        out.add(e);
      }
      e = null; continue;
    }
    if (e == null) continue;
    final i = raw.indexOf(':');
    if (i < 0) continue;
    final k = raw.substring(0, i), v = raw.substring(i + 1);
    switch (k) {
      case 'UID': e['uid'] = un(v);
      case 'DTSTART': e['start'] = t(v);
      case 'DTSTART;VALUE=DATE': e['start'] = t(v); e['allDay'] = true;
      case 'DTEND' || 'DTEND;VALUE=DATE': e['end'] = t(v);
      case 'DURATION': e['duration'] = v;
      case 'RRULE': e['rrule'] = v;
      case 'SUMMARY': e['title'] = un(v);
      case 'LOCATION': e['location'] = un(v);
      case 'DESCRIPTION': e['description'] = un(v);
    }
  }
  return out;
}
