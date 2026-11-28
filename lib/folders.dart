import 'dart:convert';
import 'dart:io';
import 'package:cryptography/cryptography.dart';
import 'backup.dart' show CategoryResult;
import 'hsb.dart';
import 'nextcloud.dart';

/// Phase 2b (2026-11-28): chosen phone folders -> Nextcloud, one encrypted file per phone file, only new/changed files
/// sent. Remote names are HMAC(path) so Nextcloud never sees file names; the encrypted manifest maps them back.
///   `<device>/folders/<folder id>/manifest.json.hsb        {format hotsync-folder-1, path, label, files: {rel: {n, size, mtime, deleted?}}}`
///   `<device>/folders/<folder id>/<n[0:2]>/<n>.hsb          the file (HSB1)`
/// A changed file overwrites its .hsb (Nextcloud keeps the old one as a version). A file deleted on the phone stays
/// backed up for [purgeAfter], then goes. tools/hsb_restore_folder.py rebuilds a folder from a download.
class FolderSpec {
  final String id, path, label;
  FolderSpec(this.id, this.path, this.label);
  static Future<FolderSpec> of(String path) async {
    final h = await Sha256().hash(utf8.encode(path));
    return FolderSpec(_hex(h.bytes).substring(0, 12), path, path.split('/').where((s) => s.isNotEmpty).last);
  }
  Map<String, dynamic> toJson() => {'id': id, 'path': path, 'label': label};
  static FolderSpec fromJson(Map j) => FolderSpec('${j['id']}', '${j['path']}', '${j['label']}');
}

String _hex(List<int> b) => b.map((x) => x.toRadixString(16).padLeft(2, '0')).join();

class FolderStats {
  int uploaded = 0, bytes = 0, failed = 0, skippedBig = 0, live = 0, pending = 0;
  String? firstError;
}

class FolderBackup {
  FolderBackup(this.nc, this.key, this.deviceFolder, this.indexDir,
      {this.maxBytes = 1 << 30, this.settle = const Duration(minutes: 2), this.purgeAfter = const Duration(days: 30)});
  final Nextcloud nc;
  final List<int> key;
  final String deviceFolder, indexDir;
  final int maxBytes;           // bigger files are skipped (and counted)
  final Duration settle;        // files modified more recently are probably still being written: next run
  final Duration purgeAfter;

  String base(FolderSpec f) => '$deviceFolder/folders/${f.id}';
  File _indexFile(FolderSpec f) => File('$indexDir/hotsync-folder-${f.id}.json');

  Future<List<int>> _nameKey() async =>
      (await Hmac.sha256().calculateMac(utf8.encode('hotsync-names-v1'), secretKey: SecretKey(key))).bytes;
  Future<String> _name(List<int> nk, String id, String rel) async =>
      _hex((await Hmac.sha256().calculateMac(utf8.encode('$id\n$rel'), secretKey: SecretKey(nk))).bytes).substring(0, 32);

  Future<Map<String, dynamic>> _loadIndex(FolderSpec f) async {
    final file = _indexFile(f);
    try { if (await file.exists()) return jsonDecode(await file.readAsString()) as Map<String, dynamic>; } catch (_) {}
    // Index lost (reinstall, new phone with the same code): start from the remote manifest, so nothing is re-sent.
    try { return jsonDecode(utf8.decode(await Hsb.decrypt(key, await nc.get('${base(f)}/manifest.json.hsb')))) as Map<String, dynamic>; } catch (_) {}
    return {'files': <String, dynamic>{}};
  }

  Future<void> _save(FolderSpec f, Map<String, dynamic> idx) async {
    final file = _indexFile(f);
    await file.parent.create(recursive: true);
    final tmp = File('${file.path}.tmp');
    await tmp.writeAsString(jsonEncode(idx));
    await tmp.rename(file.path);
  }

  Future<CategoryResult> runAll(List<FolderSpec> specs, {DateTime? deadline}) async {
    final s = FolderStats();
    for (final f in specs) { await run(f, s, deadline: deadline); }
    final note = [
      if (s.uploaded > 0) '${s.uploaded} sent',
      if (s.skippedBig > 0) '${s.skippedBig} over ${maxBytes >> 20} MB skipped',
      if (s.pending > 0) '${s.pending} left for the next run',
    ].join(' · ');
    return CategoryResult(s.failed == 0, items: s.live, bytes: s.bytes, note: note.isEmpty ? 'up to date' : note,
        error: s.failed == 0 ? null : '${s.failed} failed${s.firstError == null ? '' : ' (${s.firstError})'}');
  }

  Future<void> run(FolderSpec f, FolderStats s, {DateTime? deadline}) async {
    final root = Directory(f.path);
    List<FileSystemEntity> all;
    try {
      if (!await root.exists()) { s.failed++; s.firstError ??= '${f.label} not found'; return; }
      all = await root.list(recursive: true, followLinks: false).toList();
    } catch (_) {
      s.failed++; s.firstError ??= 'no access to ${f.label}: allow "All files access" for HoT Sync'; return;
    }
    final idx = await _loadIndex(f);
    final files = ((idx['files'] as Map?) ?? {}).cast<String, dynamic>();
    idx..['format'] = 'hotsync-folder-1'..['id'] = f.id..['path'] = f.path..['label'] = f.label..['files'] = files;
    final nk = await _nameKey();
    final made = <String>{}, seen = <String>{};
    final now = DateTime.now();
    var dirty = 0, lastSave = DateTime.now();
    final rootPath = root.path.endsWith('/') ? root.path : '${root.path}/';

    for (final e in all) {
      if (e is! File || !e.path.startsWith(rootPath)) continue;
      final rel = e.path.substring(rootPath.length);
      if (rel.split('/').any((p) => p.startsWith('.'))) continue;   // .thumbnails, .trashed-*, .pending-*
      FileStat st;
      try { st = await e.stat(); } catch (_) { continue; }
      seen.add(rel);
      if (st.size > maxBytes) { s.skippedBig++; continue; }
      final mt = st.modified.millisecondsSinceEpoch;
      final prev = files[rel] as Map?;
      if (prev != null && prev['size'] == st.size && prev['mtime'] == mt && prev['deleted'] == null) continue;
      if (now.difference(st.modified) < settle) { s.pending++; continue; }
      if (deadline != null && DateTime.now().isAfter(deadline)) { s.pending++; continue; }
      try {
        final n = (prev?['n'] as String?) ?? await _name(nk, f.id, rel);
        final dir = '${base(f)}/${n.substring(0, 2)}';
        if (made.add(dir)) await nc.mkdirs(dir);
        final len = Hsb.encryptedLength(st.size);
        await nc.putStream('$dir/$n.hsb', () => Hsb.encryptFile(key, e, st.size), len);
        files[rel] = {'n': n, 'size': st.size, 'mtime': mt};
        s.uploaded++; s.bytes += len; dirty++;
      } catch (err) {
        s.failed++; s.firstError ??= '$rel: ${err.toString().replaceFirst('Exception: ', '')}';
      }
      if (dirty > 0 && (dirty % 25 == 0 || DateTime.now().difference(lastSave) > const Duration(seconds: 30))) {
        await _save(f, idx); lastSave = DateTime.now();
      }
    }

    final cutoff = now.subtract(purgeAfter).millisecondsSinceEpoch;
    for (final rel in files.keys.toList()) {
      if (seen.contains(rel)) continue;
      final m = (files[rel] as Map).cast<String, dynamic>();
      m['deleted'] ??= now.millisecondsSinceEpoch;
      files[rel] = m;
      if ((m['deleted'] as int) < cutoff) {
        try { final n = m['n'] as String; await nc.delete('${base(f)}/${n.substring(0, 2)}/$n.hsb'); files.remove(rel); } catch (_) {}
      }
    }
    s.live += files.values.where((m) => (m as Map)['deleted'] == null).length;
    idx['updated'] = DateTime.now().toUtc().toIso8601String();
    await _save(f, idx);
    try {
      if (!made.contains(base(f))) await nc.mkdirs(base(f));
      await nc.put('${base(f)}/manifest.json.hsb', await Hsb.encrypt(key, utf8.encode(jsonEncode(idx))));
    } catch (err) {
      s.failed++; s.firstError ??= 'manifest: ${err.toString().replaceFirst('Exception: ', '')}';
    }
  }
}
