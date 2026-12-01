import 'dart:convert';
import 'dart:typed_data';
import 'package:flutter_secure_storage/flutter_secure_storage.dart';
import 'package:hotsync_device/hotsync_device.dart';
import 'folders.dart';
import 'hsb.dart';
import 'nextcloud.dart';

/// What HoT Sync backs up in phase 2a. Each is a dated, encrypted snapshot; the newest [keep] per category stay.
enum Category { sms, calls, contacts, calendar, apps, folders }

extension CategoryInfo on Category {
  String get label => const {'sms': 'Messages (SMS/MMS)', 'calls': 'Call log', 'contacts': 'Contacts', 'calendar': 'Calendar', 'apps': 'Installed apps', 'folders': 'Folders'}[name]!;
  String get ext => const {'sms': 'json', 'calls': 'json', 'contacts': 'vcf', 'calendar': 'ics', 'apps': 'json', 'folders': 'hsb'}[name]!;
}

class CategoryResult {
  final bool ok;
  final int items, bytes;
  final String? error, note;   // note: shown on the phone only (e.g. "12 sent · 3 left for the next run")
  final DateTime at;
  CategoryResult(this.ok, {this.items = 0, this.bytes = 0, this.error, this.note, DateTime? at}) : at = at ?? DateTime.now();
  Map<String, dynamic> toJson() => {'ok': ok, 'items': items, 'bytes': bytes, if (error != null) 'error': error, if (note != null) 'note': note, 'at': at.toUtc().toIso8601String()};
  static CategoryResult fromJson(Map j) => CategoryResult(j['ok'] == true, items: (j['items'] as num?)?.toInt() ?? 0,
      bytes: (j['bytes'] as num?)?.toInt() ?? 0, error: j['error']?.toString(), note: j['note']?.toString(), at: DateTime.tryParse('${j['at']}')?.toLocal());
}

/// Settings + secrets for backups, in Keystore-backed secure storage (shared with the background job).
class BackupStore {
  static const _s = FlutterSecureStorage(aOptions: AndroidOptions());
  static Future<Uint8List?> key() async { final v = await _s.read(key: 'bk_key'); return v == null ? null : base64Decode(v); }
  static Future<void> setKey(Uint8List k) => _s.write(key: 'bk_key', value: base64Encode(k));
  static Future<void> deleteKey() => _s.delete(key: 'bk_key');   // 0.6.0 panic (only after the recovery code was confirmed)
  static Future<bool> codeConfirmed() async => (await _s.read(key: 'bk_code_ok')) == 'true';
  static Future<void> setCodeConfirmed() => _s.write(key: 'bk_code_ok', value: 'true');
  static Future<NextcloudAccount?> nextcloud() async {
    final v = await _s.read(key: 'bk_nc');
    return v == null ? null : NextcloudAccount.fromJson(jsonDecode(v) as Map);
  }
  static Future<void> setNextcloud(NextcloudAccount? a) => a == null ? _s.delete(key: 'bk_nc') : _s.write(key: 'bk_nc', value: jsonEncode(a.toJson()));
  static Future<Set<Category>> enabled() async {
    final v = await _s.read(key: 'bk_cats');
    return v == null ? {} : (jsonDecode(v) as List).map((n) => Category.values.byName('$n')).toSet();
  }
  static Future<void> setEnabled(Set<Category> c) => _s.write(key: 'bk_cats', value: jsonEncode(c.map((e) => e.name).toList()));
  static Future<Map<Category, CategoryResult>> lastResults() async {
    final v = await _s.read(key: 'bk_last');
    if (v == null) return {};
    return (jsonDecode(v) as Map).map((k, r) => MapEntry(Category.values.byName('$k'), CategoryResult.fromJson(r as Map)));
  }
  static Future<void> setLastResults(Map<Category, CategoryResult> r) =>
      _s.write(key: 'bk_last', value: jsonEncode(r.map((k, v) => MapEntry(k.name, v.toJson()))));
  // 0.3.1: a Nextcloud sign-in in progress survives the app being frozen or killed while the user is in the browser.
  static Future<Map?> pendingLogin() async { final v = await _s.read(key: 'bk_nc_pending'); return v == null ? null : jsonDecode(v) as Map; }
  static Future<void> setPendingLogin(Map? m) => m == null ? _s.delete(key: 'bk_nc_pending') : _s.write(key: 'bk_nc_pending', value: jsonEncode(m));
  static Future<List<FolderSpec>> folders() async {
    final v = await _s.read(key: 'bk_dirs');
    return v == null ? [] : (jsonDecode(v) as List).map((j) => FolderSpec.fromJson(j as Map)).toList();
  }
  static Future<void> setFolders(List<FolderSpec> d) => _s.write(key: 'bk_dirs', value: jsonEncode(d.map((e) => e.toJson()).toList()));
  /// 0.5.2: a backup report PN didn't receive; resent at the next run or app start.
  static Future<Map<Category, CategoryResult>?> pendingReport() async {
    final v = await _s.read(key: 'bk_report_pending');
    if (v == null) return null;
    return (jsonDecode(v) as Map).map((k, r) => MapEntry(Category.values.byName('$k'), CategoryResult.fromJson(r as Map)));
  }
  static Future<void> setPendingReport(Map<Category, CategoryResult>? r) => r == null ? _s.delete(key: 'bk_report_pending')
      : _s.write(key: 'bk_report_pending', value: jsonEncode(r.map((k, v) => MapEntry(k.name, v.toJson()))));
  static Future<String?> folderName() => _s.read(key: 'bk_folder');
  static Future<void> setFolderName(String n) => _s.write(key: 'bk_folder', value: n);
}

class BackupRunner {
  BackupRunner(this.nc, this.key, this.folder, {this.keep = 7});
  final Nextcloud nc;
  final List<int> key;
  final String folder;   // "HoT Sync/<device folder>"
  final int keep;

  static String stamp(DateTime t) {
    final u = t.toUtc();
    String two(int n) => n.toString().padLeft(2, '0');
    return '${u.year}-${two(u.month)}-${two(u.day)}_${two(u.hour)}${two(u.minute)}Z';
  }

  /// Read one category from the phone -> (bytes, item count).
  static Future<(Uint8List, int)> read(Category c) async {
    switch (c) {
      case Category.sms:
        final sms = await HotsyncDevice.sms();
        List<Map> mms = [];
        try { mms = await HotsyncDevice.mms(); } catch (_) {/* MMS provider unavailable: SMS alone */}
        return (Uint8List.fromList(utf8.encode(jsonEncode({'format': 'hotsync-messages-1', 'sms': sms, 'mms': mms}))), sms.length + mms.length);
      case Category.calls:
        final calls = await HotsyncDevice.calls();
        return (Uint8List.fromList(utf8.encode(jsonEncode({'format': 'hotsync-calls-1', 'calls': calls}))), calls.length);
      case Category.contacts:
        final r = await HotsyncDevice.contactsVcf();
        return (Uint8List.fromList(utf8.encode('${r['vcf'] ?? ''}')), (r['count'] as num?)?.toInt() ?? 0);
      case Category.calendar:
        final r = await HotsyncDevice.calendarIcs();
        return (Uint8List.fromList(utf8.encode('${r['ics'] ?? ''}')), (r['count'] as num?)?.toInt() ?? 0);
      case Category.apps:
        final apps = await HotsyncDevice.apps();
        return (Uint8List.fromList(utf8.encode(jsonEncode({'format': 'hotsync-apps-1', 'apps': apps}))), apps.length);
      case Category.folders:
        throw StateError('folders are not a snapshot (FolderBackup)');
    }
  }

  /// Encrypt + upload one snapshot, then prune to the newest [keep]. [data] overrides reading from the phone (tests).
  Future<CategoryResult> backup(Category c, {(Uint8List, int)? data, DateTime? now}) async {
    try {
      final (plain, items) = data ?? await read(c);
      final enc = await Hsb.encrypt(key, plain);
      final dir = '$folder/${c.name}';
      await nc.mkdirs(dir);
      await nc.put('$dir/${stamp(now ?? DateTime.now())}.${c.ext}.hsb', enc);
      final files = (await nc.list(dir)).where((n) => n.endsWith('.${c.ext}.hsb')).toList()..sort();
      for (final old in files.take(files.length > keep ? files.length - keep : 0)) { await nc.delete('$dir/$old'); }
      return CategoryResult(true, items: items, bytes: enc.length);
    } catch (e) {
      final msg = e.toString();
      return CategoryResult(false, error: msg.contains('permission') ? 'permission not granted on the phone' : msg.replaceFirst('Exception: ', ''));
    }
  }

  Future<Map<Category, CategoryResult>> run(Set<Category> cats) async {
    final out = <Category, CategoryResult>{};
    for (final c in Category.values.where((c) => c != Category.folders && cats.contains(c))) { out[c] = await backup(c); }
    return out;
  }
}
