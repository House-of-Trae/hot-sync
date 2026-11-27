import 'package:flutter/material.dart';
import '../models.dart';
import '../theme.dart';

String ago(DateTime? t) {
  if (t == null) return 'never';
  final d = DateTime.now().difference(t);
  if (d.inMinutes < 1) return 'just now';
  if (d.inMinutes < 60) return '${d.inMinutes} min ago';
  if (d.inHours < 48) return '${d.inHours} h ago';
  return '${d.inDays} days ago';
}

Color levelColour(String l) => switch (l) { 'critical' => Brand.red, 'high' => Brand.amber, _ => Brand.cyan };

class HomeScreen extends StatelessWidget {
  final Summary? summary;
  final String? error, notice;
  final Future<void> Function() onRefresh;
  final VoidCallback onSettings;
  final VoidCallback? onDismissNotice;
  const HomeScreen({super.key, required this.summary, required this.onRefresh, required this.onSettings, this.error, this.notice, this.onDismissNotice});

  @override
  Widget build(BuildContext context) {
    final s = summary;
    return Scaffold(
      appBar: AppBar(
        title: const Wordmark(size: 22),
        actions: [IconButton(onPressed: onSettings, icon: const Icon(Icons.settings_outlined), tooltip: 'Settings')],
      ),
      body: RefreshIndicator(
        color: Brand.blue,
        onRefresh: onRefresh,
        child: ListView(
          padding: const EdgeInsets.fromLTRB(16, 8, 16, 32),
          children: [
            if (notice != null) Padding(
              padding: const EdgeInsets.only(bottom: 12),
              child: Card(child: ListTile(
                leading: const Icon(Icons.fingerprint, color: Brand.blueLight),
                title: Text(notice!, style: const TextStyle(fontSize: 14)),
                trailing: IconButton(icon: const Icon(Icons.close, size: 18), onPressed: onDismissNotice, tooltip: 'Dismiss'),
              )),
            ),
            if (error != null) _Banner(text: error!, colour: Brand.amber),
            if (s == null && error == null) const Padding(padding: EdgeInsets.only(top: 80), child: Center(child: CircularProgressIndicator())),
            if (s != null) ...[
              _StateCard(s),
              const SizedBox(height: 12),
              Row(children: [
                Expanded(child: _Stat(label: 'Alerts', value: '${s.firing}', colour: s.firing > 0 ? Brand.amber : Brand.green)),
                const SizedBox(width: 10),
                Expanded(child: _Stat(label: 'Services', value: '${s.servicesTotal}', sub: s.servicesBad > 0 ? '${s.servicesBad} down' : 'all up',
                    colour: s.servicesBad > 0 ? Brand.red : Brand.green)),
                const SizedBox(width: 10),
                Expanded(child: _Stat(label: 'Backups 26 h', value: '${s.backupsLast26h}', sub: 'newest ${ago(s.newestBackup)}',
                    colour: s.overdue.isNotEmpty ? Brand.amber : Brand.green)),
              ]),
              if (s.overdue.isNotEmpty) ...[
                const _Heading('Backups overdue'),
                ...s.overdue.map((o) => _Row(title: o.service, sub: o.detail, colour: Brand.amber)),
              ],
              const _Heading('Alerts'),
              if (!s.alertsSourceOk) const _Banner(text: 'Some alert sources could not be read just now.', colour: Brand.muted),
              if (s.alerts.isEmpty) const _Empty('No alerts firing.'),
              ...s.alerts.map((a) => _Row(title: a.instance != null ? '${a.name} · ${a.instance}' : a.name,
                  sub: a.message.isNotEmpty ? a.message : a.source, colour: levelColour(a.level), trailing: ago(a.since))),
              const _Heading('Signals'),
              if (s.signals.where((x) => x.type != 'backup_overdue').isEmpty) const _Empty('No open signals.'),
              ...s.signals.where((x) => x.type != 'backup_overdue').map((x) =>
                  _Row(title: x.service.isEmpty ? x.type : x.service, sub: x.detail, colour: levelColour(x.severity), trailing: ago(x.firedAt))),
              const SizedBox(height: 16),
              Text('Updated ${ago(s.generatedAt)} · pull down to refresh', textAlign: TextAlign.center,
                  style: const TextStyle(color: Brand.muted, fontSize: 12)),
            ],
          ],
        ),
      ),
    );
  }
}

class _StateCard extends StatelessWidget {
  final Summary s;
  const _StateCard(this.s);
  @override
  Widget build(BuildContext context) {
    final (label, colour, icon) = switch (s.state) {
      'critical' => ('Needs attention now', Brand.red, Icons.error_outline),
      'attention' => ('Some things need a look', Brand.amber, Icons.warning_amber_outlined),
      _ => ('All good', Brand.green, Icons.check_circle_outline),
    };
    return Card(child: Padding(
      padding: const EdgeInsets.all(16),
      child: Row(children: [
        Icon(icon, color: colour, size: 30),
        const SizedBox(width: 12),
        Expanded(child: Text(label, style: const TextStyle(fontSize: 18, fontWeight: FontWeight.w600))),
      ]),
    ));
  }
}

class _Stat extends StatelessWidget {
  final String label, value;
  final String? sub;
  final Color colour;
  const _Stat({required this.label, required this.value, required this.colour, this.sub});
  @override
  Widget build(BuildContext context) => Card(child: Padding(
        padding: const EdgeInsets.all(12),
        child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
          Text(label, style: const TextStyle(color: Brand.muted, fontSize: 12)),
          const SizedBox(height: 4),
          Text(value, style: TextStyle(color: colour, fontSize: 24, fontWeight: FontWeight.w700, fontFeatures: const [FontFeature.tabularFigures()])),
          if (sub != null) Text(sub!, maxLines: 1, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Brand.muted, fontSize: 11)),
        ]),
      ));
}

class _Heading extends StatelessWidget {
  final String text;
  const _Heading(this.text);
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.fromLTRB(2, 22, 2, 8),
        child: Text(text.toUpperCase(), style: const TextStyle(color: Brand.muted, fontSize: 12, letterSpacing: 1.6, fontWeight: FontWeight.w600)),
      );
}

class _Row extends StatelessWidget {
  final String title, sub;
  final Color colour;
  final String? trailing;
  const _Row({required this.title, required this.sub, required this.colour, this.trailing});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 8),
        child: Card(child: Padding(
          padding: const EdgeInsets.all(12),
          child: Row(crossAxisAlignment: CrossAxisAlignment.start, children: [
            Container(width: 4, height: 36, decoration: BoxDecoration(color: colour, borderRadius: BorderRadius.circular(2))),
            const SizedBox(width: 10),
            Expanded(child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
              Text(title, style: const TextStyle(fontWeight: FontWeight.w600)),
              if (sub.isNotEmpty) Text(sub, maxLines: 3, overflow: TextOverflow.ellipsis, style: const TextStyle(color: Brand.muted, fontSize: 13)),
            ])),
            if (trailing != null) Text(trailing!, style: const TextStyle(color: Brand.muted, fontSize: 11)),
          ]),
        )),
      );
}

class _Banner extends StatelessWidget {
  final String text;
  final Color colour;
  const _Banner({required this.text, required this.colour});
  @override
  Widget build(BuildContext context) => Padding(
        padding: const EdgeInsets.only(bottom: 10),
        child: Text(text, style: TextStyle(color: colour)),
      );
}

class _Empty extends StatelessWidget {
  final String text;
  const _Empty(this.text);
  @override
  Widget build(BuildContext context) => Padding(padding: const EdgeInsets.all(4), child: Text(text, style: const TextStyle(color: Brand.muted)));
}
