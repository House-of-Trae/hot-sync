import 'dart:async';
import 'package:flutter/material.dart';
import 'package:flutter/services.dart';
import 'package:permission_handler/permission_handler.dart';
import 'package:url_launcher/url_launcher.dart';
import '../backup.dart';
import '../folders.dart';
import 'folder_picker.dart';
import 'restore_screen.dart';
import '../background.dart';
import '../hsb.dart';
import '../lock.dart';
import '../nextcloud.dart';
import '../theme.dart';
import 'home.dart' show ago;

const nextcloudServer = 'https://cloud.privatenexus.net';

class BackupScreen extends StatefulWidget {
  final AppLock lock;
  final String deviceName, deviceId, appVersion;
  const BackupScreen({super.key, required this.lock, required this.deviceName, required this.deviceId, required this.appVersion});
  @override
  State<BackupScreen> createState() => _BackupState();
}

class _BackupState extends State<BackupScreen> with WidgetsBindingObserver {
  NextcloudAccount? acct;
  bool codeOk = false, busy = false, waiting = false;
  String? code, msg;
  Set<Category> enabled = {};
  List<FolderSpec> dirs = [];
  Map<Category, CategoryResult> last = {};
  final confirm = TextEditingController();

  @override
  void initState() { super.initState(); WidgetsBinding.instance.addObserver(this); _load().then((_) => _resumePending()); }

  @override
  void dispose() { WidgetsBinding.instance.removeObserver(this); super.dispose(); }

  @override
  void didChangeAppLifecycleState(AppLifecycleState s) { if (s == AppLifecycleState.resumed) _resumePending(); }

  Future<void> _load() async {
    acct = await BackupStore.nextcloud();
    codeOk = await BackupStore.codeConfirmed();
    enabled = await BackupStore.enabled();
    dirs = await BackupStore.folders();
    last = await BackupStore.lastResults();
    if (await BackupStore.key() == null) await BackupStore.setKey(Hsb.newKey());
    if (!codeOk) code = Hsb.recoveryCode((await BackupStore.key())!);
    if (mounted) setState(() {});
  }

  Future<void> _connect() async {
    setState(() { busy = true; waiting = true; msg = null; });
    try {
      final l = await Nextcloud.startLogin(nextcloudServer);
      await BackupStore.setPendingLogin({'login': l.loginUrl, 'endpoint': l.pollEndpoint, 'token': l.pollToken,
                                         'started': DateTime.now().toIso8601String()});
      // In-app browser tab: HoT Sync stays alive while you sign in (an external browser let Android freeze or kill it).
      await launchUrl(Uri.parse(l.loginUrl), mode: LaunchMode.inAppBrowserView);
      await _resumePending();
    } catch (e) {
      if (mounted) setState(() { msg = e.toString().replaceFirst('Exception: ', ''); busy = false; waiting = false; });
    }
  }

  bool _polling = false;
  /// Poll a saved sign-in until Nextcloud hands over the app password (or 20 minutes pass). Safe to call any time.
  Future<void> _resumePending() async {
    if (_polling) return;
    final p = await BackupStore.pendingLogin();
    if (p == null || acct != null) return;
    final started = DateTime.tryParse('${p['started']}') ?? DateTime.now();
    _polling = true;
    if (mounted) setState(() { waiting = true; busy = true; });
    try {
      final l = NextcloudLogin('${p['login']}', '${p['endpoint']}', '${p['token']}');
      NextcloudAccount? a;
      while (a == null && mounted && waiting && DateTime.now().difference(started) < const Duration(minutes: 20)) {
        a = await Nextcloud.poll(l);
        if (a == null) await Future.delayed(const Duration(seconds: 2));
      }
      if (a == null) {
        if (mounted && waiting) setState(() => msg = 'Nextcloud sign-in timed out. Try again.');
        if (DateTime.now().difference(started) >= const Duration(minutes: 20)) await BackupStore.setPendingLogin(null);
        return;
      }
      await BackupStore.setPendingLogin(null);
      await BackupStore.setNextcloud(a);
      final short = widget.deviceId.length >= 8 ? widget.deviceId.substring(0, 8) : widget.deviceId;
      await BackupStore.setFolderName('HoT Sync/${widget.deviceName.replaceAll(RegExp(r'[^A-Za-z0-9 ._-]'), '')}-$short');
      if (mounted) setState(() { acct = a; msg = 'Nextcloud connected.'; });
    } catch (e) {
      if (mounted) setState(() => msg = e.toString().replaceFirst('Exception: ', ''));
    } finally {
      _polling = false;
      if (mounted) setState(() { busy = false; waiting = false; });
    }
  }

  Future<void> _confirmCode() async {
    final lastGroup = code!.split('-').last;
    if (confirm.text.trim().toUpperCase() != lastGroup) { setState(() => msg = 'That doesn\'t match the last group of your code.'); return; }
    await BackupStore.setCodeConfirmed();
    setState(() { codeOk = true; code = null; msg = null; });
  }

  /// A new phone can take the code of the phone it replaces: then every backup (old and new) opens with one code.
  Future<void> _useExistingCode() async {
    final t = TextEditingController();
    final v = await showDialog<String>(context: context, builder: (c) => AlertDialog(title: const Text('Your recovery code'),
        content: TextField(controller: t, textCapitalization: TextCapitalization.characters, style: const TextStyle(fontFamily: 'monospace'),
            decoration: const InputDecoration(hintText: 'ABCD-EFGH-…')),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Cancel')),
          FilledButton(onPressed: () => Navigator.pop(c, t.text), child: const Text('Use it'))]));
    if (v == null) return;
    final k = Hsb.keyFromCode(v);
    if (k == null) { setState(() => msg = 'That isn\'t a valid recovery code (a letter may be mistyped).'); return; }
    await BackupStore.setKey(k);
    await BackupStore.setCodeConfirmed();
    setState(() { codeOk = true; code = null; msg = 'Using your existing recovery code.'; });
  }

  Future<bool> _permission(Category c) async {
    final p = switch (c) {
      Category.sms => Permission.sms,
      Category.calls => Permission.phone,
      Category.contacts => Permission.contacts,
      Category.calendar => Permission.calendarFullAccess,
      Category.apps => null,
      Category.folders => Permission.manageExternalStorage,
    };
    if (p == null) return true;
    final s = await p.request();
    if (s.isPermanentlyDenied) { await openAppSettings(); return false; }
    return s.isGranted;
  }

  Future<void> _toggle(Category c, bool on) async {
    if (on && !await _permission(c)) { setState(() => msg = 'Android didn\'t grant access for ${c.label}.'); return; }
    final next = {...enabled}..removeWhere((x) => x == c);
    if (on) next.add(c);
    await BackupStore.setEnabled(next);
    if (next.isNotEmpty) { await scheduleDailyBackup(); } else { await cancelDailyBackup(); }
    setState(() => enabled = next);
  }

  Future<void> _addDir() async {
    if (!await Permission.manageExternalStorage.isGranted && !await _permission(Category.folders)) {
      setState(() => msg = 'HoT Sync needs "All files access" to read your folders.'); return;
    }
    if (!mounted) return;
    final path = await Navigator.push<String>(context, MaterialPageRoute(builder: (_) => const FolderPicker()));
    if (path == null) return;
    if (dirs.any((d) => d.path == path || path.startsWith('${d.path}/') || d.path.startsWith('$path/'))) {
      setState(() => msg = 'That folder overlaps one you already back up.'); return;
    }
    final next = [...dirs, await FolderSpec.of(path)];
    await BackupStore.setFolders(next);
    setState(() { dirs = next; msg = null; });
  }

  Future<void> _removeDir(FolderSpec d) async {
    final next = dirs.where((x) => x.id != d.id).toList();
    await BackupStore.setFolders(next);
    setState(() { dirs = next; msg = '${d.label} won\'t be backed up any more. Copies already in Nextcloud stay.'; });
  }

  Widget? _resultLine(Category c) {
    final r = last[c];
    if (r == null) return null;
    final text = r.ok ? '${r.items} files · ${r.note ?? ''} · ${ago(r.at)}' : 'Problem ${ago(r.at)}: ${r.error ?? ''}';
    return Text(text, style: TextStyle(color: r.ok ? Brand.muted : Brand.amber, fontSize: 12));
  }

  Future<void> _backupNow() async {
    setState(() { busy = true; msg = null; });
    try {
      final r = await runBackupNow(appVersion: widget.appVersion);
      final bad = r.entries.where((e) => !e.value.ok).map((e) => e.key.label).toList();
      last = await BackupStore.lastResults();
      setState(() => msg = r.isEmpty ? 'Nothing to back up yet.' : bad.isEmpty ? 'Backup complete.' : 'Backup finished with problems: ${bad.join(', ')}.');
    } finally {
      if (mounted) setState(() => busy = false);
    }
  }

  Future<void> _showCode() async {
    if (!await widget.lock.unlock(reason: 'Show the backup recovery code')) return;
    final k = await BackupStore.key();
    if (!mounted || k == null) return;
    await showDialog(context: context, builder: (c) => AlertDialog(title: const Text('Recovery code'),
        content: SelectableText(Hsb.recoveryCode(k), style: const TextStyle(fontFamily: 'monospace', fontSize: 16)),
        actions: [TextButton(onPressed: () => Navigator.pop(c), child: const Text('Close'))]));
  }

  Future<void> _disconnect() async {
    if (!await widget.lock.unlock(reason: 'Disconnect Nextcloud')) return;
    try { if (acct != null) await Nextcloud(acct!).revoke(); } catch (_) {}
    await BackupStore.setNextcloud(null);
    await cancelDailyBackup();
    setState(() => acct = null);
  }

  Widget _step(int n, String title, bool done, Widget body) => Card(child: Padding(
        padding: const EdgeInsets.all(14),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Row(children: [
            CircleAvatar(radius: 12, backgroundColor: done ? Brand.green : Brand.line,
                child: done ? const Icon(Icons.check, size: 15, color: Colors.white) : Text('$n', style: const TextStyle(fontSize: 12))),
            const SizedBox(width: 10),
            Text(title, style: const TextStyle(fontWeight: FontWeight.w600, fontSize: 16)),
          ]),
          const SizedBox(height: 10),
          body,
        ]),
      ));

  @override
  Widget build(BuildContext context) {
    final ready = acct != null && codeOk;
    return Scaffold(
      appBar: AppBar(title: const Text('Backup')),
      body: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 28), children: [
        const Text('Backs up what your other apps don\'t, encrypted on this phone before it leaves it, to your Nextcloud. '
            'Daily, on Wi-Fi while charging.', style: TextStyle(color: Brand.muted, fontSize: 13)),
        const SizedBox(height: 12),
        if (msg != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: Text(msg!, style: const TextStyle(color: Brand.amber))),
        _step(1, 'Connect Nextcloud', acct != null, acct != null
            ? Row(children: [Expanded(child: Text('${acct!.user} on cloud.privatenexus.net', style: const TextStyle(color: Brand.muted))),
                TextButton(onPressed: _disconnect, child: const Text('Disconnect'))])
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                Text(waiting ? 'Finish signing in to Nextcloud in your browser, then come back here.'
                    : 'Signs in to your Nextcloud in the browser. HoT Sync gets its own app password, which you can revoke in Nextcloud.',
                    style: const TextStyle(color: Brand.muted)),
                const SizedBox(height: 10),
                waiting ? OutlinedButton(onPressed: () async { await BackupStore.setPendingLogin(null); setState(() => waiting = false); }, child: const Text('Cancel'))
                    : FilledButton(onPressed: busy ? null : _connect, child: const Text('Connect Nextcloud')),
              ])),
        const SizedBox(height: 10),
        _step(2, 'Save your recovery code', codeOk, codeOk
            ? Row(children: [const Expanded(child: Text('Saved. Without it, the backups can\'t be read.', style: TextStyle(color: Brand.muted))),
                TextButton(onPressed: _showCode, child: const Text('Show'))])
            : Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
                const Text('Your backups are encrypted with a key that never leaves this phone. Save this code in your personal vault '
                    'now -- it is the only way to read the backups on a new phone.', style: TextStyle(color: Brand.muted)),
                const SizedBox(height: 10),
                if (code != null) Container(padding: const EdgeInsets.all(12), decoration: BoxDecoration(color: Brand.navy, borderRadius: BorderRadius.circular(10), border: Border.all(color: Brand.line)),
                    child: SelectableText(code!, style: const TextStyle(fontFamily: 'monospace', fontSize: 16, height: 1.5))),
                if (code != null) TextButton.icon(onPressed: () => Clipboard.setData(ClipboardData(text: code!)), icon: const Icon(Icons.copy, size: 16), label: const Text('Copy')),
                TextField(controller: confirm, textCapitalization: TextCapitalization.characters,
                    decoration: const InputDecoration(labelText: 'Type the last group to confirm you saved it', border: OutlineInputBorder())),
                const SizedBox(height: 8),
                FilledButton(onPressed: _confirmCode, child: const Text('I\'ve saved it')),
                TextButton(onPressed: _useExistingCode, child: const Text('I already have a code (from another phone)')),
              ])),
        const SizedBox(height: 10),
        _step(3, 'What to back up', enabled.isNotEmpty, Column(children: [
          for (final c in Category.values.where((c) => c != Category.folders)) SwitchListTile(contentPadding: EdgeInsets.zero, value: enabled.contains(c),
              onChanged: ready ? (v) => _toggle(c, v) : null, title: Text(c.label),
              subtitle: last[c] == null ? null : Text(last[c]!.ok ? '${last[c]!.items} items · ${(last[c]!.bytes / 1024).ceil()} KB · ${ago(last[c]!.at)}'
                  : 'Failed ${ago(last[c]!.at)}: ${last[c]!.error ?? ''}', style: TextStyle(color: last[c]!.ok ? Brand.muted : Brand.amber, fontSize: 12)),
              activeTrackColor: Brand.blue),
          if (!ready) const Text('Connect Nextcloud and save your code first.', style: TextStyle(color: Brand.muted, fontSize: 12)),
        ])),
        const SizedBox(height: 10),
        _step(4, 'Folders', enabled.contains(Category.folders) && dirs.isNotEmpty, Column(crossAxisAlignment: CrossAxisAlignment.stretch, children: [
          const Text('Files no other app keeps: Downloads, Documents, WhatsApp or Signal backups. Each file is encrypted, '
              'and only new or changed files are sent.', style: TextStyle(color: Brand.muted, fontSize: 13)),
          SwitchListTile(contentPadding: EdgeInsets.zero, value: enabled.contains(Category.folders),
              onChanged: ready ? (v) => _toggle(Category.folders, v) : null, title: const Text('Back up chosen folders'),
              subtitle: _resultLine(Category.folders), activeTrackColor: Brand.blue),
          for (final d in dirs) ListTile(contentPadding: EdgeInsets.zero, dense: true, leading: const Icon(Icons.folder_outlined),
              title: Text(d.label), subtitle: Text(d.path.replaceFirst(phoneRoot, 'Phone'), style: const TextStyle(color: Brand.muted, fontSize: 12)),
              trailing: IconButton(icon: const Icon(Icons.close), tooltip: 'Stop backing up', onPressed: () => _removeDir(d))),
          const SizedBox(height: 6),
          OutlinedButton.icon(onPressed: ready && enabled.contains(Category.folders) ? _addDir : null,
              icon: const Icon(Icons.create_new_folder_outlined), label: const Text('Add folder')),
        ])),
        const SizedBox(height: 14),
        if (acct != null) Padding(padding: const EdgeInsets.only(bottom: 10), child: OutlinedButton.icon(
            onPressed: busy ? null : () => Navigator.push(context, MaterialPageRoute(builder: (_) => RestoreScreen(account: acct!))).then((_) => _load()),
            icon: const Icon(Icons.restore), label: const Text('Restore from a backup'))),
        FilledButton.icon(onPressed: ready && enabled.isNotEmpty && !busy ? _backupNow : null,
            icon: busy ? const SizedBox(width: 18, height: 18, child: CircularProgressIndicator(strokeWidth: 2, color: Colors.white)) : const Icon(Icons.backup_outlined),
            label: Text(busy ? 'Backing up…' : 'Back up now')),
      ]),
    );
  }
}
