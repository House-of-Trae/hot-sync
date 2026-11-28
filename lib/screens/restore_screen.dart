import 'package:flutter/material.dart';
import 'package:hotsync_device/hotsync_device.dart';
import 'package:permission_handler/permission_handler.dart';
import '../backup.dart';
import '../hsb.dart';
import '../nextcloud.dart';
import '../restore.dart';
import '../theme.dart';
import 'home.dart' show ago;

/// Phase 3: "Set up this phone from a backup". Reads only; nothing in Nextcloud is changed.
class RestoreScreen extends StatefulWidget {
  final NextcloudAccount account;
  const RestoreScreen({super.key, required this.account});
  @override
  State<RestoreScreen> createState() => _RestoreState();
}

class _RestoreState extends State<RestoreScreen> {
  final code = TextEditingController();
  bool ownCode = false, busy = false, adopted = false;
  List<String> devices = [];
  String? device, msg;
  BackupSet? set;
  final picked = <String>{};                 // category names + "folder:<id>"
  final results = <String, RestoreOutcome>{};
  List<Map>? missing;
  String? progress;
  Restorer? r;

  @override
  void initState() { super.initState(); _init(); }

  Future<void> _init() async {
    ownCode = await BackupStore.codeConfirmed() && await BackupStore.key() != null;
    setState(() {});
  }

  Future<List<int>?> _key() async {
    if (ownCode && code.text.trim().isEmpty) return BackupStore.key();
    return Hsb.keyFromCode(code.text);
  }

  Future<void> _find() async {
    final k = await _key();
    if (k == null) { setState(() => msg = 'That isn\'t a valid recovery code. Check it and try again.'); return; }
    setState(() { busy = true; msg = null; set = null; devices = []; });
    try {
      r = Restorer(Nextcloud(widget.account), k);
      devices = await r!.devices();
      if (devices.isEmpty) msg = 'No HoT Sync backups in this Nextcloud yet.';
      if (devices.length == 1) await _load(devices.first);
    } catch (e) {
      msg = e.toString().replaceFirst('Exception: ', '');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _load(String d) async {
    setState(() { busy = true; device = d; msg = null; set = null; picked.clear(); results.clear(); missing = null; });
    try {
      set = await r!.load(d);
      picked..addAll(set!.latest.keys.map((c) => c.name))..addAll(set!.folders.map((f) => 'folder:${f['id']}'));
      // A fresh phone takes the code it just proved, so its own backups carry on with the same code.
      if (!await BackupStore.codeConfirmed() && code.text.trim().isNotEmpty) {
        await BackupStore.setKey(Hsb.keyFromCode(code.text)!);
        await BackupStore.setCodeConfirmed();
        adopted = true;
      }
    } on WrongCode catch (e) {
      msg = e.toString();
    } catch (e) {
      msg = e.toString().replaceFirst('Exception: ', '');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<bool> _confirm(String title, String body, String ok) async =>
      await showDialog<bool>(context: context, builder: (c) => AlertDialog(title: Text(title), content: Text(body), actions: [
            TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Skip')),
            FilledButton(onPressed: () => Navigator.pop(c, true), child: Text(ok))])) ?? false;

  Future<void> _step(String key, String label, Future<RestoreOutcome> Function() run) async {
    setState(() => progress = label);
    try { results[key] = await run(); }
    catch (e) {
      final t = e.toString();
      results[key] = RestoreOutcome(false, t.contains('permission') || t.contains('default SMS') ? 'Android didn\'t allow it' : t.replaceFirst('Exception: ', ''));
    }
    if (mounted) setState(() {});
  }

  Future<void> _restore() async {
    final b = set!, rr = r!;
    setState(() { busy = true; results.clear(); });
    try {
      if (picked.contains('sms')) {
        if (await _confirm('Restore messages', 'Android only lets the default SMS app put messages back. HoT Sync will ask '
            'to be your SMS app for a minute, restore, then take you to settings to switch back to your usual messages app. '
            'Texts that arrive meanwhile are kept.', 'Continue')) {
          if (await HotsyncDevice.requestDefaultSms()) {
            await _step('sms', 'Restoring messages…', () => rr.messages(b));
            if (mounted) {
              await showDialog<void>(context: context, builder: (c) => AlertDialog(title: const Text('Switch messages back'),
                  content: const Text('Now set your usual messages app (e.g. Messages) as the SMS app again: Default apps → SMS app.'),
                  actions: [FilledButton(onPressed: () => Navigator.pop(c), child: const Text('Open settings'))]));
              await HotsyncDevice.openDefaultApps();
            }
          } else {
            results['sms'] = RestoreOutcome(false, 'Skipped: HoT Sync wasn\'t made the SMS app');
          }
        } else {
          results['sms'] = RestoreOutcome(false, 'Skipped');
        }
      }
      if (picked.contains('calls')) {
        if ((await Permission.phone.request()).isGranted) { await _step('calls', 'Restoring the call log…', () => rr.calls(b)); }
        else { results['calls'] = RestoreOutcome(false, 'Android didn\'t allow call-log access'); }
      }
      if (picked.contains('calendar')) {
        if ((await Permission.calendarFullAccess.request()).isGranted) { await _step('calendar', 'Restoring the calendar…', () => rr.calendar(b)); }
        else { results['calendar'] = RestoreOutcome(false, 'Android didn\'t allow calendar access'); }
      }
      for (final f in b.folders.where((f) => picked.contains('folder:${f['id']}'))) {
        if (!(await Permission.manageExternalStorage.request()).isGranted) { results['folder:${f['id']}'] = RestoreOutcome(false, 'Needs "All files access"'); continue; }
        await _step('folder:${f['id']}', 'Restoring ${f['label']}…', () => rr.folder(b, f, progress: (d, t) { if (mounted) setState(() => progress = 'Restoring ${f['label']}… $d of $t'); }));
      }
      if (picked.contains('apps')) { await _step('apps', 'Checking apps…', () async { missing = await rr.missingApps(b); return RestoreOutcome(true, '${missing!.length} apps from the backup aren\'t on this phone'); }); }
      if (picked.contains('contacts')) { await _step('contacts', 'Opening Contacts…', () => rr.contacts(b)); }   // last: it leaves the app
    } finally {
      if (mounted) setState(() { busy = false; progress = null; });
    }
  }

  String _catLabel(Category c) => c.label;

  @override
  Widget build(BuildContext context) {
    final b = set;
    return Scaffold(
      appBar: AppBar(title: const Text('Restore from a backup')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 28), children: [
        const Text('Puts a phone\'s backups back onto this phone: messages, call log, calendar, contacts, folders, and a list '
            'of its apps to reinstall. Things already here are kept; nothing in Nextcloud is changed.', style: TextStyle(color: Brand.muted, fontSize: 13)),
        const SizedBox(height: 12),
        if (msg != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(msg!, style: const TextStyle(color: Brand.amber))),
        Card(child: Padding(padding: const EdgeInsets.all(14), child: Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Recovery code', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
          const SizedBox(height: 8),
          TextField(controller: code, textCapitalization: TextCapitalization.characters, style: const TextStyle(fontFamily: 'monospace'),
              decoration: InputDecoration(border: const OutlineInputBorder(),
                  labelText: ownCode ? 'Leave empty to use this phone\'s code' : 'The code from your personal vault')),
          const SizedBox(height: 8),
          FilledButton(onPressed: busy ? null : _find, child: const Text('Find backups')),
        ]))),
        if (devices.length > 1) ...[
          const SizedBox(height: 10),
          const Text('Restore from', style: TextStyle(fontWeight: FontWeight.w600)),
          RadioGroup<String>(groupValue: device, onChanged: (v) { if (!busy && v != null) _load(v); }, child: Column(children: [
            for (final d in devices) RadioListTile<String>(value: d, enabled: !busy,
                title: Text(d.replaceFirst(RegExp(r'-[0-9a-f]{8}$'), '')), subtitle: Text(d, style: const TextStyle(fontSize: 11, color: Brand.muted))),
          ])),
        ],
        if (adopted) const Padding(padding: EdgeInsets.only(top: 8),
            child: Text('This phone now uses the same recovery code, so its own backups can be read with it too.', style: TextStyle(color: Brand.green, fontSize: 12))),
        if (b != null) ...[
          const SizedBox(height: 12),
          Text('${b.label}${b.newest == null ? '' : ' · backed up ${ago(b.newest!)}'}', style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
          for (final c in snapshotCats.where(b.latest.containsKey)) CheckboxListTile(contentPadding: EdgeInsets.zero,
              value: picked.contains(c.name), onChanged: busy ? null : (v) => setState(() => v! ? picked.add(c.name) : picked.remove(c.name)),
              title: Text(_catLabel(c)), subtitle: _sub(c.name, stampTime(b.latest[c]!))),
          for (final f in b.folders) CheckboxListTile(contentPadding: EdgeInsets.zero,
              value: picked.contains('folder:${f['id']}'), onChanged: busy ? null : (v) => setState(() => v! ? picked.add('folder:${f['id']}') : picked.remove('folder:${f['id']}')),
              title: Text('Folder: ${f['label']}'),
              subtitle: _sub('folder:${f['id']}', DateTime.tryParse('${f['updated']}')?.toLocal(),
                  extra: '${(f['files'] as Map).values.where((m) => (m as Map)['deleted'] == null).length} files → ${'${f['path']}'.replaceFirst('/storage/emulated/0', 'Phone')}')),
          const SizedBox(height: 10),
          FilledButton.icon(onPressed: busy || picked.isEmpty ? null : _restore,
              icon: busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.restore),
              label: Text(busy ? (progress ?? 'Working…') : 'Restore ${picked.length} item${picked.length == 1 ? '' : 's'}')),
        ],
        if (missing != null && missing!.isNotEmpty) ...[
          const SizedBox(height: 16),
          const Text('Apps to reinstall', style: TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
          for (final a in missing!) ListTile(contentPadding: EdgeInsets.zero, dense: true, title: Text('${a['label']}'),
              subtitle: Text('${a['package']}', style: const TextStyle(fontSize: 11, color: Brand.muted)),
              trailing: TextButton(onPressed: () => HotsyncDevice.openStore('${a['package']}'), child: const Text('Get'))),
        ],
      ]),
    );
  }

  Widget? _sub(String key, DateTime? at, {String? extra}) {
    final res = results[key];
    if (res != null) return Text(res.text, style: TextStyle(color: res.ok ? Brand.green : Brand.amber, fontSize: 12));
    final parts = [?extra, if (at != null) 'from ${ago(at)}'];
    return parts.isEmpty ? null : Text(parts.join(' · '), style: const TextStyle(color: Brand.muted, fontSize: 12));
  }
}
