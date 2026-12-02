import 'package:flutter/material.dart';
import '../controls.dart';
import '../models.dart';
import '../theme.dart';
import 'home.dart' show ago;

/// Your devices: every phone and computer signed in to HoT Sync as you. Removing one cuts it off in PrivateNexus at
/// once (its next call signs it out) -- for a lost phone or an old PC. Removed ones are listed underneath.
class DevicesScreen extends StatefulWidget {
  final Controls controls;
  const DevicesScreen({super.key, required this.controls});
  @override
  State<DevicesScreen> createState() => _DevicesState();
}

class _DevicesState extends State<DevicesScreen> {
  List<DeviceItem>? items;
  String? error;
  bool showRemoved = false;

  Future<void> load() async {
    try { final r = await widget.controls.api.devices(); if (mounted) setState(() { items = r; error = null; }); }
    catch (e) { if (mounted) setState(() => error = e.toString()); }
  }

  @override
  void initState() { super.initState(); load(); }

  static IconData icon(String platform) => switch (platform) {
        'windows' || 'linux' || 'macos' => Icons.computer,
        'android' || 'ios' => Icons.phone_android,
        _ => Icons.devices_other,
      };

  static String platformName(String p) => switch (p) { 'windows' => 'Windows', 'android' => 'Android', 'ios' => 'iOS',
        'macos' => 'macOS', 'linux' => 'Linux', _ => 'Unknown' };

  Future<void> remove(DeviceItem d) => widget.controls.run(context,
      title: 'Remove ${d.name}?',
      body: 'PrivateNexus stops accepting ${d.name} straight away: it is signed out the next time it connects. '
          'Its backups stay in Nextcloud. Signing in on it again adds it back.',
      confirm: 'Remove', danger: true,
      action: () async { await widget.controls.api.removeDevice(d.id); await load(); return '${d.name} removed.'; });

  Widget tile(DeviceItem d) {
    final details = [
      platformName(d.platform),
      if (d.appVersion.isNotEmpty) 'HoT Sync ${d.appVersion}',
      d.removed ? 'removed ${ago(d.revokedAt)}' : 'last seen ${ago(d.lastSeenAt)}',
      if (d.lastBackupAt != null) 'backup ${ago(d.lastBackupAt)}',
    ].join(' · ');
    return Card(child: ListTile(
      leading: Icon(icon(d.platform), color: d.removed ? Brand.muted : Brand.blueLight),
      title: Row(children: [
        Flexible(child: Text(d.name, overflow: TextOverflow.ellipsis, style: TextStyle(color: d.removed ? Brand.muted : null))),
        if (d.current) Container(margin: const EdgeInsets.only(left: 8), padding: const EdgeInsets.symmetric(horizontal: 6, vertical: 2),
            decoration: BoxDecoration(color: Brand.blue.withValues(alpha: 0.25), borderRadius: BorderRadius.circular(4)),
            child: const Text('This device', style: TextStyle(fontSize: 11))),
      ]),
      subtitle: Text(details, style: const TextStyle(fontSize: 12)),
      trailing: d.current || d.removed ? null
          : IconButton(icon: const Icon(Icons.delete_outline, color: Brand.red), tooltip: 'Remove', onPressed: () => remove(d)),
    ));
  }

  @override
  Widget build(BuildContext context) {
    final all = items ?? [];
    final active = all.where((d) => !d.removed).toList();
    final removed = all.where((d) => d.removed).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Your devices')),
      body: RefreshIndicator(onRefresh: load, color: Brand.blue, child: ListView(padding: const EdgeInsets.all(16), children: [
        if (error != null) Padding(padding: const EdgeInsets.only(bottom: 12), child: Text(error!, style: const TextStyle(color: Brand.amber))),
        if (items == null && error == null) const Padding(padding: EdgeInsets.only(top: 80), child: Center(child: CircularProgressIndicator())),
        ...active.map(tile),
        if (removed.isNotEmpty) TextButton(onPressed: () => setState(() => showRemoved = !showRemoved),
            child: Text(showRemoved ? 'Hide removed devices' : 'Show ${removed.length} removed device${removed.length == 1 ? '' : 's'}')),
        if (showRemoved) ...removed.map(tile),
      ])),
    );
  }
}
