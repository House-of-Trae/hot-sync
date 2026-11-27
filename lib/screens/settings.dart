import 'package:flutter/material.dart';
import '../theme.dart';

class SettingsScreen extends StatelessWidget {
  final String? name, role, deviceName, appVersion;
  final Future<void> Function() onSignOut;
  const SettingsScreen({super.key, this.name, this.role, this.deviceName, this.appVersion, required this.onSignOut});

  @override
  Widget build(BuildContext context) {
    return Scaffold(
      appBar: AppBar(title: const Text('Settings')),
      body: ListView(padding: const EdgeInsets.all(16), children: [
        Card(child: Column(children: [
          ListTile(leading: const Icon(Icons.person_outline), title: Text(name ?? '—'), subtitle: Text('Role: ${role ?? '—'}')),
          const Divider(height: 1),
          ListTile(leading: const Icon(Icons.phone_android), title: Text(deviceName ?? 'This device'),
              subtitle: const Text('Listed in PrivateNexus under Admin → Devices')),
        ])),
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
            if (ok == true) await onSignOut();
          },
          child: const Text('Sign out and remove this device'),
        ),
        const SizedBox(height: 24),
        Text('HoT Sync ${appVersion ?? ''}', textAlign: TextAlign.center, style: const TextStyle(color: Brand.muted, fontSize: 12)),
      ]),
    );
  }
}
