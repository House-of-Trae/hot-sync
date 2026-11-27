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
}
