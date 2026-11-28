import 'dart:io';
import 'package:flutter/material.dart';
import '../theme.dart';

const phoneRoot = '/storage/emulated/0';

/// Folders people usually want and no other app backs up (shown when they exist on this phone).
const _suggested = {
  'Download': 'Downloads',
  'Documents': 'Documents',
  'Recordings': 'Recordings',
  'Android/media/com.whatsapp/WhatsApp/Databases': 'WhatsApp chat backups',
  'Android/media/com.whatsapp/WhatsApp/Backups': 'WhatsApp settings backups',
  'Signal': 'Signal backups',
  'Backups': 'Backups',
};

/// Pick a folder on the phone (needs "All files access"). Returns its absolute path.
class FolderPicker extends StatefulWidget {
  const FolderPicker({super.key});
  @override
  State<FolderPicker> createState() => _FolderPickerState();
}

class _FolderPickerState extends State<FolderPicker> {
  String cur = phoneRoot;
  List<Directory> dirs = [];
  String? err;

  @override
  void initState() { super.initState(); _open(phoneRoot); }

  void _open(String p) {
    try {
      final d = Directory(p).listSync(followLinks: false).whereType<Directory>()
          .where((d) => !d.path.split('/').last.startsWith('.')).toList()
        ..sort((a, b) => a.path.toLowerCase().compareTo(b.path.toLowerCase()));
      setState(() { cur = p; dirs = d; err = null; });
    } catch (_) {
      setState(() => err = 'Can\'t open that folder.');
    }
  }

  String get _shown => cur == phoneRoot ? 'Phone' : 'Phone/${cur.substring(phoneRoot.length + 1)}';
  bool get _photos => RegExp(r'/(DCIM|Pictures|Movies)(/|$)').hasMatch(cur);

  @override
  Widget build(BuildContext context) {
    final sugg = cur == phoneRoot ? _suggested.entries.where((e) => Directory('$phoneRoot/${e.key}').existsSync()).toList() : const <MapEntry<String, String>>[];
    return Scaffold(
      appBar: AppBar(title: const Text('Choose a folder'),
          leading: IconButton(icon: const Icon(Icons.arrow_back), onPressed: () {
            if (cur == phoneRoot) { Navigator.pop(context); } else { _open(Directory(cur).parent.path); }
          })),
      body: Column(children: [
        Padding(padding: const EdgeInsets.fromLTRB(16, 8, 16, 4),
            child: Row(children: [const Icon(Icons.folder_open, size: 18, color: Brand.muted), const SizedBox(width: 8),
              Expanded(child: Text(_shown, style: const TextStyle(color: Brand.muted), overflow: TextOverflow.ellipsis))])),
        if (err != null) Padding(padding: const EdgeInsets.all(8), child: Text(err!, style: const TextStyle(color: Brand.amber))),
        if (_photos) const Padding(padding: EdgeInsets.fromLTRB(16, 4, 16, 4),
            child: Text('Immich already backs up your photos and videos, so this would be a second copy.', style: TextStyle(color: Brand.amber, fontSize: 12))),
        Expanded(child: ListView(children: [
          if (sugg.isNotEmpty) const Padding(padding: EdgeInsets.fromLTRB(16, 8, 16, 2), child: Text('Suggested', style: TextStyle(fontWeight: FontWeight.w600))),
          for (final e in sugg) ListTile(leading: const Icon(Icons.star_outline, color: Brand.blue), title: Text(e.value),
              subtitle: Text(e.key, style: const TextStyle(fontSize: 12, color: Brand.muted)),
              trailing: TextButton(onPressed: () => Navigator.pop(context, '$phoneRoot/${e.key}'), child: const Text('Choose')),
              onTap: () => _open('$phoneRoot/${e.key}')),
          if (sugg.isNotEmpty) const Divider(),
          for (final d in dirs) ListTile(leading: const Icon(Icons.folder_outlined), title: Text(d.path.split('/').last), onTap: () => _open(d.path)),
          if (dirs.isEmpty && err == null) const Padding(padding: EdgeInsets.all(16), child: Text('No folders inside.', style: TextStyle(color: Brand.muted))),
        ])),
        SafeArea(child: Padding(padding: const EdgeInsets.all(16), child: SizedBox(width: double.infinity,
            child: FilledButton.icon(onPressed: cur == phoneRoot ? null : () => Navigator.pop(context, cur),
                icon: const Icon(Icons.check), label: Text(cur == phoneRoot ? 'Open a folder to choose it' : 'Back up "${cur.split('/').last}"'))))),
      ]),
    );
  }
}
