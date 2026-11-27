import 'package:flutter/material.dart';
import '../api.dart';
import '../controls.dart';
import '../models.dart';
import '../theme.dart';
import 'home.dart' show ago;

class ApprovalsScreen extends StatefulWidget {
  final Api api;
  final Controls controls;
  const ApprovalsScreen({super.key, required this.api, required this.controls});
  @override
  State<ApprovalsScreen> createState() => _ApprovalsState();
}

class _ApprovalsState extends State<ApprovalsScreen> {
  List<ApprovalRequest>? items;
  String? error;
  Future<void> load() async {
    try { final r = await widget.api.approvals(); if (mounted) setState(() { items = r; error = null; }); }
    catch (e) { if (mounted) setState(() => error = e.toString()); }
  }
  @override
  void initState() { super.initState(); load(); }

  Future<void> decide(ApprovalRequest r, bool approve) => widget.controls.run(context,
      title: '${approve ? 'Approve' : 'Reject'} #${r.id}',
      body: approve ? 'PrivateNexus runs "${r.action}" on ${r.service} now.' : 'The request is closed and nothing runs.',
      confirm: approve ? 'Approve' : 'Reject', danger: approve,
      action: () async { await widget.api.decide(r.id, approve); await load(); return approve ? 'Approved -- PrivateNexus is running it.' : 'Rejected.'; });

  @override
  Widget build(BuildContext context) => Scaffold(
        appBar: AppBar(title: const Text('Approvals')),
        body: RefreshIndicator(onRefresh: load, child: ListView(padding: const EdgeInsets.fromLTRB(16, 4, 16, 24), children: [
          if (error != null) Text(error!, style: const TextStyle(color: Brand.amber)),
          if (items == null && error == null) const Padding(padding: EdgeInsets.all(40), child: Center(child: CircularProgressIndicator())),
          if (items != null && items!.isEmpty) const Padding(padding: EdgeInsets.all(8), child: Text('Nothing waiting for approval.', style: TextStyle(color: Brand.muted))),
          ...(items ?? []).map((r) => Card(margin: const EdgeInsets.only(bottom: 10), child: Padding(
                padding: const EdgeInsets.all(14),
                child: Column(crossAxisAlignment: CrossAxisAlignment.start, children: [
                  Text('#${r.id} · ${r.action}', style: const TextStyle(fontWeight: FontWeight.w600)),
                  Text(r.service, style: const TextStyle(fontSize: 16)),
                  Text('Asked by ${r.proposedBy} · ${ago(r.proposedAt)}${r.expiresAt != null ? ' · expires ${ago(r.expiresAt).replaceAll(' ago', '')}' : ''}',
                      style: const TextStyle(color: Brand.muted, fontSize: 12)),
                  const SizedBox(height: 10),
                  Row(children: [
                    Expanded(child: OutlinedButton(onPressed: () => decide(r, false), child: const Text('Reject'))),
                    const SizedBox(width: 10),
                    Expanded(child: FilledButton(style: FilledButton.styleFrom(minimumSize: const Size.fromHeight(40)), onPressed: () => decide(r, true), child: const Text('Approve'))),
                  ]),
                ]),
              ))),
        ])),
      );
}
