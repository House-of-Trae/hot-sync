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
  final List<SilencedAlert> silenced;
  final bool canOperate, canAdmin;

  Summary({this.silenced = const [], this.canOperate = false, this.canAdmin = false, this.generatedAt, this.servicesTotal = 0, this.servicesByStatus = const {}, this.alertsSourceOk = true,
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
      silenced: ((al['silenced'] as List?) ?? []).map((s) => SilencedAlert.fromJson(s as Map)).toList(),
      canOperate: ((j['can'] as Map?) ?? {})['operate'] == true,
      canAdmin: ((j['can'] as Map?) ?? {})['admin'] == true,
    );
  }
}

class AlertItem {
  final String id, name, level, message, source;
  final String? instance;
  final DateTime? since;
  AlertItem({this.id = '', required this.name, required this.level, this.message = '', this.source = '', this.instance, this.since});
  factory AlertItem.fromJson(Map j) => AlertItem(id: '${j['id'] ?? ''}', name: '${j['name'] ?? 'Alert'}', level: '${j['level'] ?? 'warning'}',
      message: '${j['message'] ?? ''}', source: '${j['source'] ?? ''}', instance: j['instance']?.toString(), since: Summary._t(j['since']));
}

class Signal {
  final String id, type, severity, service, detail;
  final DateTime? firedAt;
  final bool acknowledged;
  Signal({this.id = '', this.type = '', this.severity = '', this.service = '', this.detail = '', this.firedAt, this.acknowledged = false});
  factory Signal.fromJson(Map j) => Signal(id: '${j['id'] ?? ''}', type: '${j['type'] ?? ''}', severity: '${j['severity'] ?? ''}',
      service: '${j['service'] ?? ''}', detail: '${j['detail'] ?? ''}', firedAt: Summary._t(j['fired_at']), acknowledged: j['acknowledged'] == true);
}

class SilencedAlert {
  final String id, name, silenceId, reason, by;
  final String? instance;
  final DateTime? until;
  SilencedAlert({required this.id, required this.name, required this.silenceId, this.reason = '', this.by = '', this.instance, this.until});
  factory SilencedAlert.fromJson(Map j) => SilencedAlert(id: '${j['id']}', name: '${j['name'] ?? ''}', silenceId: '${j['silence_id']}',
      reason: '${j['reason'] ?? ''}', by: '${j['by'] ?? ''}', instance: j['instance']?.toString(), until: Summary._t(j['until']));
}

class ServiceItem {
  final String id, name, status, container;
  final bool restartable;
  ServiceItem({required this.id, required this.name, required this.status, this.container = '', this.restartable = false});
  factory ServiceItem.fromJson(Map j) => ServiceItem(id: '${j['id']}', name: '${j['name'] ?? ''}', status: '${j['status'] ?? 'unknown'}',
      container: '${j['container_name'] ?? ''}', restartable: j['restartable'] == true);
}

class ApprovalRequest {
  final String id, service, action, proposedBy;
  final DateTime? proposedAt, expiresAt;
  ApprovalRequest({required this.id, this.service = '', this.action = '', this.proposedBy = '', this.proposedAt, this.expiresAt});
  factory ApprovalRequest.fromJson(Map j) => ApprovalRequest(id: '${j['id']}', service: '${j['service_name'] ?? ''}', action: '${j['action_type'] ?? ''}',
      proposedBy: '${j['proposed_by'] ?? ''}', proposedAt: Summary._t(j['proposed_at']), expiresAt: Summary._t(j['expires_at']));
}

class AppUpdate {
  final String requestId, name, slug, blocked;
  final int newerImages, newerVersions;
  AppUpdate({required this.requestId, required this.name, this.slug = '', this.blocked = '', this.newerImages = 0, this.newerVersions = 0});
  bool get canUpdateNow => blocked.isEmpty && newerImages > 0;
  factory AppUpdate.fromJson(Map j) {
    final u = (j['updates'] as Map?) ?? {};
    return AppUpdate(requestId: '${j['request_id']}', name: '${j['app_name'] ?? j['slug'] ?? ''}', slug: '${j['slug'] ?? ''}',
        blocked: j['can_upgrade'] == null ? '' : '${j['can_upgrade']}', newerImages: (u['count'] as num?)?.toInt() ?? 0,
        newerVersions: (u['versions'] as num?)?.toInt() ?? 0);
  }
}

/// /api/mobile/devices -- the signed-in user's own devices (HoT Sync on phones and PCs).
class DeviceItem {
  final String id, name, platform, appVersion;
  final DateTime? createdAt, lastSeenAt, revokedAt, lastBackupAt;
  final bool current;
  DeviceItem({required this.id, required this.name, this.platform = '', this.appVersion = '', this.createdAt, this.lastSeenAt,
      this.revokedAt, this.lastBackupAt, this.current = false});
  bool get removed => revokedAt != null;
  static DateTime? _t(dynamic v) => v == null ? null : DateTime.tryParse(v.toString())?.toLocal();
  factory DeviceItem.fromJson(Map j) => DeviceItem(
        id: '${j['id'] ?? ''}', name: '${j['name'] ?? 'Device'}', platform: '${j['platform'] ?? ''}',
        appVersion: '${j['app_version'] ?? ''}', createdAt: _t(j['created_at']), lastSeenAt: _t(j['last_seen_at']),
        revokedAt: _t(j['revoked_at']), lastBackupAt: _t(j['last_backup_at']), current: j['current'] == true);
}
