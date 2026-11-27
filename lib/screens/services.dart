import 'package:flutter/material.dart';
import '../api.dart';
import '../controls.dart';
import '../models.dart';
import '../theme.dart';

Color statusColour(String s) => switch (s) {
      'healthy' || 'up' || 'running' => Brand.green,
      'down' || 'unhealthy' => Brand.red,
      'degraded' || 'warning' => Brand.amber,
      _ => Brand.muted,
    };

class ServicesScreen extends StatefulWidget {
  final Api api;
  final Controls controls;
  final bool canOperate;
  const ServicesScreen({super.key, required this.api, required this.controls, required this.canOperate});
  @override
  State<ServicesScreen> createState() => _ServicesState();
}

class _ServicesState extends State<ServicesScreen> {
  List<ServiceItem>? items;
  String? error, filter = '';
  Future<void> load() async {
    try { final s = await widget.api.services(); if (mounted) setState(() { items = s; error = null; }); }
    catch (e) { if (mounted) setState(() => error = e.toString()); }
  }
  @override
  void initState() { super.initState(); load(); }

  Future<void> restart(ServiceItem s, {bool force = false}) => widget.controls.run(context,
      title: force ? 'Restart ${s.name} anyway' : 'Restart ${s.name}',
      body: force ? 'Services that depend on ${s.name} may blip while it restarts.'
                  : 'PrivateNexus restarts the container ${s.container}. If your action policy needs approval, it is queued instead.',
      confirm: 'Restart', danger: force,
      action: () async {
        final r = await widget.api.restart(s, force: force);
        if (r.needsForce && mounted) { WidgetsBinding.instance.addPostFrameCallback((_) => restart(s, force: true)); }
        return r.message;
      });

  @override
  Widget build(BuildContext context) {
    final shown = (items ?? []).where((s) => (filter ?? '').isEmpty || s.name.toLowerCase().contains(filter!.toLowerCase())).toList();
    return Scaffold(
      appBar: AppBar(title: const Text('Services')),
      body: RefreshIndicator(
        onRefresh: load,
        child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
          TextField(decoration: const InputDecoration(prefixIcon: Icon(Icons.search), hintText: 'Find a service', border: OutlineInputBorder()),
              onChanged: (v) => setState(() => filter = v)),
          const SizedBox(height: 10),
          if (!widget.canOperate) const Padding(padding: EdgeInsets.only(bottom: 8),
              child: Text('Your role can view services; restarts need the operator role.', style: TextStyle(color: Brand.muted))),
          if (error != null) Text(error!, style: const TextStyle(color: Brand.amber)),
          if (items == null && error == null) const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator())),
          ...shown.map((s) => Card(margin: const EdgeInsets.only(bottom: 8), child: ListTile(
                leading: Icon(Icons.circle, size: 12, color: statusColour(s.status)),
                title: Text(s.name), subtitle: Text(s.status, style: const TextStyle(color: Brand.muted)),
                trailing: widget.canOperate && s.restartable
                    ? IconButton(icon: const Icon(Icons.restart_alt), tooltip: 'Restart', onPressed: () => restart(s)) : null,
              ))),
        ]),
      ),
    );
  }
}
