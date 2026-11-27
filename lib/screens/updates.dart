import 'package:flutter/material.dart';
import '../api.dart';
import '../controls.dart';
import '../models.dart';
import '../theme.dart';

class UpdatesScreen extends StatefulWidget {
  final Api api;
  final Controls controls;
  const UpdatesScreen({super.key, required this.api, required this.controls});
  @override
  State<UpdatesScreen> createState() => _UpdatesState();
}

class _UpdatesState extends State<UpdatesScreen> {
  List<AppUpdate>? items;
  String? error;
  Future<void> load() async {
    try { final r = await widget.api.appUpdates(); if (mounted) setState(() { items = r; error = null; }); }
    catch (e) { if (mounted) setState(() => error = e.toString()); }
  }
  @override
  void initState() { super.initState(); load(); }

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('App updates')),
        body: RefreshIndicator(onRefresh: load, child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
          const Text('Newer images of the same version can be applied here. New versions (and anything with release notes '
              'to read) are chosen in PrivateNexus on the web.', style: TextStyle(color: Brand.muted, fontSize: 13)),
          const SizedBox(height: 10),
          if (error != null) Text(error!, style: const TextStyle(color: Brand.amber)),
          if (items == null && error == null) const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator())),
          if (items != null && items!.isEmpty) const Text('Every Catalogue app is up to date.', style: TextStyle(color: Brand.muted)),
          ...(items ?? []).map((u) => Card(margin: const EdgeInsets.only(bottom: 8), child: ListTile(
                title: Text(u.name),
                subtitle: Text([
                  if (u.newerImages > 0) '${u.newerImages} newer image${u.newerImages > 1 ? 's' : ''}',
                  if (u.newerVersions > 0) 'new version available (web)',
                  if (u.blocked.isNotEmpty && u.newerImages > 0) u.blocked,
                ].join(' · '), style: const TextStyle(color: Brand.muted)),
                trailing: u.canUpdateNow ? FilledButton(
                  style: FilledButton.styleFrom(minimumSize: const Size(0, 36)),
                  onPressed: () => widget.controls.run(context, title: 'Update ${u.name}',
                      body: 'PrivateNexus copies the app first, applies the newer images, health-checks it and rolls back by itself if it fails.',
                      confirm: 'Update', action: () async { await widget.api.upgrade(u); await load(); return "Update started for ${u.name} -- you'll get a notification when it finishes."; }),
                  child: const Text('Update')) : null,
              ))),
        ])),
      );
}
