import 'package:flutter/material.dart';
import '../theme.dart';

class SettingsScreen extends StatefulWidget {
  final String? name, role, deviceName, appVersion;
  final Future<void> Function() onSignOut;
  final bool lockOn, lockAvailable;
  final Future<bool> Function(bool on) onLockChanged;
  const SettingsScreen({super.key, this.name, this.role, this.deviceName, this.appVersion, required this.onSignOut,
      required this.lockOn, required this.lockAvailable, required this.onLockChanged});
  @override
  State<SettingsScreen> createState() => _SettingsState();
}

class _SettingsState extends State<SettingsScreen> {
  late bool lockOn = widget.lockOn;

  @override
  Widget build(BuildContext context) {
    final w = widget;
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(child: Column(children: [
          ListTile(leading: const Icon(Icons.person_outline), title: Text(w.name ?? '—'), subtitle: Text('Role: ${w.role ?? '—'}')),
          const Divider(height: 1),
          ListTile(leading: const Icon(Icons.phone_android), title: Text(w.deviceName ?? 'This device'),
              subtitle: const Text('Listed in PrivateNexus under Admin → Devices')),
        ])),
        const SizedBox(height: 12),
        Card(child: SwitchListTile(
          secondary: const Icon(Icons.fingerprint),
          title: const Text('Fingerprint / screen lock'),
          subtitle: Text(w.lockAvailable ? 'Asked when you open HoT Sync and after 2 minutes away' : 'Set a screen lock in Android settings first'),
          value: lockOn && w.lockAvailable,
          activeTrackColor: Brand.blue,
          onChanged: !w.lockAvailable ? null : (v) async { if (await w.onLockChanged(v)) setState(() => lockOn = v); },
        )),
        const SizedBox(height: 20),
        FilledButton(
          style: FilledButton.styleFrom(backgroundColor: Brand.slate, foregroundColor: Brand.red, side: const BorderSide(color: Brand.line)),
          onPressed: () async {
            final ok = await showDialog<bool>(context: context, builder: (c) => AlertDialog(
              title: const Text('Sign out and remove this device?'),
              content: const Text('PrivateNexus stops accepting this phone. Sign in again to add it back.'),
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
