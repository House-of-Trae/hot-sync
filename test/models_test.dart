import 'package:flutter_test/flutter_test.dart';
import 'package:hot_sync/models.dart';

void main() {
  test('summary parses the PN /api/mobile/summary shape and derives state', () {
    final s = Summary.fromJson({
      'ok': true, 'generated_at': '2026-11-27T17:00:00Z',
      'services': {'total': 40, 'by_status': {'healthy': 38, 'down': 1, 'degraded': 1}},
      'alerts': {'ok': true, 'counts': {'high': 1, 'warning': 2}, 'top': [{'name': 'Service down', 'level': 'high', 'instance': 'nextcloud', 'since': '2026-11-27T16:00:00Z'}]},
      'signals': [{'type': 'backup_overdue', 'severity': 'critical', 'service': 'sn-monitor', 'detail': '34 h old'}],
      'backups': {'newest': '2026-11-27T14:55:00Z', 'last_26h': 12, 'overdue': [{'service': 'sn-monitor', 'detail': '34 h old'}]},
    });
    expect(s.servicesTotal, 40);
    expect(s.servicesBad, 1);
    expect(s.firing, 3);
    expect(s.alerts.single.instance, 'nextcloud');
    expect(s.overdue.single.service, 'sn-monitor');
    expect(s.state, 'critical');
  });
  test('missing parts are empty, not a crash; quiet fleet = good', () {
    final s = Summary.fromJson({'ok': true});
    expect(s.firing, 0);
    expect(s.state, 'good');
  });

  test('phase 1: ids, silenced alerts, role capabilities and app updates parse', () {
    final s = Summary.fromJson({
      'alerts': {'top': [{'id': 'svc:1', 'name': 'Service down', 'level': 'high'}],
                 'silenced': [{'id': 'svc:2', 'name': 'Backup unverified', 'silence_id': '9', 'reason': 'known', 'by': 'tristian', 'until': '2026-11-28T10:00:00Z'}]},
      'signals': [{'id': 'aaaa', 'type': 'latency', 'severity': 'warning', 'service': 'x', 'acknowledged': true}],
      'can': {'operate': true, 'admin': false},
    });
    expect(s.alerts.single.id, 'svc:1');
    expect(s.silenced.single.silenceId, '9');
    expect(s.signals.single.acknowledged, true);
    expect(s.canOperate, true);
    expect(s.canAdmin, false);
    final u = AppUpdate.fromJson({'request_id': 'r1', 'app_name': 'Nextcloud', 'can_upgrade': null, 'updates': {'count': 2, 'versions': 0}});
    expect(u.canUpdateNow, true);
    final v = AppUpdate.fromJson({'request_id': 'r2', 'app_name': 'Immich', 'can_upgrade': 'an upgrade is running', 'updates': {'count': 1}});
    expect(v.canUpdateNow, false);
  });
}
