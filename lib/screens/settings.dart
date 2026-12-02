import 'package:flutter/material.dart';
import 'package:hotsync_device/hotsync_device.dart';
import '../panic.dart';
import '../platform.dart';
import '../controls.dart';
import 'devices.dart';
import 'help.dart';
import '../theme.dart';

class SettingsScreen extends StatefulWidget {
  final String? name, role, deviceName, appVersion;
  final Future<void> Function() onSignOut;
  final bool lockOn, lockAvailable;
  final Future<bool> Function(bool on) onLockChanged;
  final PanicService? panic;
  final Controls? controls;
  const SettingsScreen({super.key, this.name, this.role, this.deviceName, this.appVersion, required this.onSignOut,
      required this.lockOn, required this.lockAvailable, required this.onLockChanged, this.panic, this.controls});
  @override
  State<SettingsScreen> createState() => _SettingsState();
}

class _SettingsState extends State<SettingsScreen> {
  late bool lockOn = widget.lockOn;
  Map panicSt = {};
  PanicMode mode = PanicMode.rehearsal;
  String? testResult;
  bool testing = false;

  @override
  void initState() { super.initState(); if (Device.android) _loadPanic(); }

  Future<void> _loadPanic() async {
    try { final st = await HotsyncDevice.panicState(); final m = await widget.panic?.mode() ?? PanicMode.rehearsal; if (mounted) setState(() { panicSt = st; mode = m; }); } catch (_) {}
  }

  Widget _panicCard() {
    final p = widget.panic;
    final trigger = panicSt['triggerLabel'] as String? ?? panicSt['trigger'] as String?;
    final ignored = panicSt['ignoredFrom'] as String?;
    return Card(child: Padding(padding: const EdgeInsets.fromLTRB(16, 12, 16, 12), child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
      const Row(children: [Icon(Icons.warning_amber_rounded, color: Brand.red), SizedBox(width: 12), Text('Panic button', style: TextStyle(fontSize: 16, fontWeight: FontWeight.w600))]),
      const SizedBox(height: 8),
      Text(trigger == null
          ? 'Not connected. Install Ripple from F-Droid, open it and choose HoT Sync as a panic responder; HoT Sync then asks you to allow it.'
          : 'Connected: $trigger. When you press its panic button: an alert by SMS, PrivateNexus Lockdown (Hard), this phone removed, '
            'and HoT Sync wiped (sign-in, Nextcloud link, and the backup key if you confirmed its recovery code).',
          style: const TextStyle(color: Brand.muted, fontSize: 13)),
      if (ignored != null) Padding(padding: const EdgeInsets.only(top: 8),
          child: Text('Ignored a panic signal from $ignored (not the connected app).', style: const TextStyle(color: Brand.red, fontSize: 12))),
      if (trigger != null && p != null) SwitchListTile(
        contentPadding: EdgeInsets.zero,
        title: Text(mode == PanicMode.live ? 'Armed: a press runs the full panic' : 'Rehearsal: a press only sends a TEST alert'),
        value: mode == PanicMode.live, activeTrackColor: Brand.red,
        onChanged: (v) async {
          // Arming needs the fingerprint: it's the step that makes a press disruptive.
          if (v && !await widget.onLockChanged(lockOn)) return;
          await p.setMode(v ? PanicMode.live : PanicMode.rehearsal);
          setState(() => mode = v ? PanicMode.live : PanicMode.rehearsal);
        },
      ),
      if (p != null) Row(children: [
        OutlinedButton(onPressed: testing ? null : () async {
          setState(() { testing = true; testResult = null; });
          final o = await p.run(test: true);
          if (mounted) setState(() { testing = false; testResult = o.lines().join(' '); });
        }, child: Text(testing ? 'Testing…' : 'Test panic')),
        const SizedBox(width: 12),
        if (trigger != null) TextButton(onPressed: () async { await HotsyncDevice.panicDisconnect(); await p.setMode(PanicMode.rehearsal); _loadPanic(); },
            child: const Text('Disconnect')),
      ]),
      if (testResult != null) Text(testResult!, style: const TextStyle(fontSize: 12)),
      TextButton.icon(icon: const Icon(Icons.menu_book_outlined, size: 18), label: const Text('How to set it up'),
          onPressed: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const HelpScreen(open: 'panic')))),
    ])));
  }

  @override
  Widget build(BuildContext context) {
    final w = widget;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(child: Column(children: [
          ListTile(leading: const Icon(Icons.person_outline), title: Text(w.name ?? '—'), subtitle: Text('Role: ${w.role ?? '—'}')),
          const Divider(height: 1),
          ListTile(leading: Icon(Device.desktop ? Icons.computer : Icons.phone_android), title: Text(w.deviceName ?? 'This device'),
              subtitle: const Text('Listed in PrivateNexus under Admin → Devices')),
          if (w.controls != null) ...[
            const Divider(height: 1),
            ListTile(leading: const Icon(Icons.devices_other), title: const Text('Your devices'),
                subtitle: const Text('Your phones and computers with HoT Sync; remove a lost one'), trailing: const Icon(Icons.chevron_right),
                onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => DevicesScreen(controls: w.controls!)))),
          ],
        ])),
        const SizedBox(height: 12),
        Card(child: SwitchListTile(
          secondary: const Icon(Icons.fingerprint),
          title: Text(Device.lockSetting),
          subtitle: Text(w.lockAvailable ? 'Asked when you open HoT Sync and after 2 minutes away' : Device.lockMissing),
          value: lockOn && w.lockAvailable,
          activeTrackColor: Brand.blue,
          onChanged: !w.lockAvailable ? null : (v) async { if (await w.onLockChanged(v)) setState(() => lockOn = v); },
        )),
        if (Device.android) const SizedBox(height: 12),
        if (Device.android) Card(child: ListTile(leading: const Icon(Icons.menu_book_outlined, color: Brand.blue), title: const Text('How-to guides'),
            subtitle: const Text('Backups, restore, alerts, panic button, lost phone'), trailing: const Icon(Icons.chevron_right),
            onTap: () => Navigator.push(context, MaterialPageRoute(builder: (_) => const HelpScreen())))),
        if (Device.android) const SizedBox(height: 12),
        if (Device.android) _panicCard(),
        const SizedBox(height: 20),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Brand.slate, foregroundColor: Brand.red, side: const BorderSide(color: Brand.line)),
          onPressed: () async {
            final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
              title: const Text('Sign out and remove this device?'),
              content: Text('PrivateNexus stops accepting this ${Device.noun}. Sign in again to add it back.'),
              actions: [TextButton(onPressed: () => Navigator.pop(c, false), child: const Text('Cancel')),
                        TextButton(onPressed: () => Navigator.pop(c, true), child: const Text('Sign out'))],
            ));
            if (ok == true) await w.onSignOut();
          },
          child: const Text('Sign out and remove this device'),
        ),
        const SizedBox(height: 24),
        Text('HoT Sync ${w.appVersion ?? ''}', textAlign: TextAlign.center, style: const TextStyle(color: Brand.muted, fontSize: 12)),
      ]),
    );
  }
}
