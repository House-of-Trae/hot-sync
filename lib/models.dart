/// /api/mobile/summary -- what the Home screen shows. Parsing is lenient: a missing part shows as empty, not a crash.
class Summary {
  final DateTime? generatedAt;
  final int servicesTotal;
  final Map<String, int> servicesByStatus;
  final bool alertsSourceOk;
  final Map<String, int> alertCounts;
  final List<AlertItem> alerts;
  final List<Signal> signals;
  final DateTime? newestBackup;
  final int backupsLast26h;
  final List<Signal> overdue;

  Summary({this.generatedAt, this.servicesTotal = 0, this.servicesByStatus = const {}, this.alertsSourceOk = true,
      this.alertCounts = const {}, this.alerts = const [], this.signals = const [], this.newestBackup,
      this.backupsLast26h = 0, this.overdue = const []});

  int get firing => alertCounts.values.fold(0, (a, b) => a + b);
  int get servicesBad => (servicesByStatus['down'] ?? 0) + (servicesByStatus['unhealthy'] ?? 0);
  int get servicesWarn => (servicesByStatus['degraded'] ?? 0) + (servicesByStatus['warning'] ?? 0);

  /// Overall state for the header: critical > attention > good.
  String get state {
    if ((alertCounts['critical'] ?? 0) > 0 || servicesBad > 0) return 'critical';
    if (firing > 0 || servicesWarn > 0 || overdue.isNotEmpty) return 'attention';
    return 'good';
  }

  static DateTime? _t(dynamic v) => v == null ? null : DateTime.tryParse(v.toString())?.toLocal();

  factory Summary.fromJson(Map<String, dynamic> j) {
    final svc = (j['services'] as Map?) ?? {};
    final al = (j['alerts'] as Map?) ?? {};
    final bk = (j['backups'] as Map?) ?? {};
    Map<String, int> ints(dynamic m) => ((m as Map?) ?? {}).map((k, v) => MapEntry(k.toString(), (v as num?)?.toInt() ?? 0));
    return Summary(
      generatedAt: _t(j['generated_at']),
      servicesTotal: (svc['total'] as num?)?.toInt() ?? 0,
      servicesByStatus: ints(svc['by_status']),
      alertsSourceOk: al['ok'] != false,
      alertCounts: ints(al['counts']),
      alerts: ((al['top'] as List?) ?? []).map((a) => AlertItem.fromJson(a as Map)).toList(),
      signals: ((j['signals'] as List?) ?? []).map((s) => Signal.fromJson(s as Map)).toList(),
      newestBackup: _t(bk['newest']),
      backupsLast26h: (bk['last_26h'] as num?)?.toInt() ?? 0,
      overdue: ((bk['overdue'] as List?) ?? []).map((s) => Signal.fromJson(s as Map)).toList(),
    );
  }
}

class AlertItem {
  final String name, level, message, source;
  final String? instance;
  final DateTime? since;
  AlertItem({required this.name, required this.level, this.message = '', this.source = '', this.instance, this.since});
  factory AlertItem.fromJson(Map j) => AlertItem(name: '${j['name'] ?? 'Alert'}', level: '${j['level'] ?? 'warning'}',
      message: '${j['message'] ?? ''}', source: '${j['source'] ?? ''}', instance: j['instance']?.toString(), since: Summary._t(j['since']));
}

class Signal {
  final String type, severity, service, detail;
  final DateTime? firedAt;
  Signal({this.type = '', this.severity = '', this.service = '', this.detail = '', this.firedAt});
  factory Signal.fromJson(Map j) => Signal(type: '${j['type'] ?? ''}', severity: '${j['severity'] ?? ''}',
      service: '${j['service'] ?? ''}', detail: '${j['detail'] ?? ''}', firedAt: Summary._t(j['fired_at']));
}
