import 'package:flutter/material.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:hot_sync/api.dart';
import 'package:hot_sync/auth.dart';
import 'package:hot_sync/controls.dart';
import 'package:hot_sync/lock.dart';
import 'package:hot_sync/models.dart';
import 'package:hot_sync/oidc.dart';
import 'package:hot_sync/screens/devices.dart';

class FakeApi extends Api {
  FakeApi(this.list) : super(AuthService(flow: LoopbackFlow()));
  final List<Map<String, dynamic>> list;
  final removed = <String>[];
  @override
  Future<List<DeviceItem>> devices() async => [for (final d in list) DeviceItem.fromJson(d)];
  @override
  Future<void> removeDevice(String id) async => removed.add(id);
}

final now = DateTime.now().toUtc();
final rows = <Map<String, dynamic>>[
  {'id': 'pc', 'name': 'Traebake', 'platform': 'windows', 'app_version': '0.7.1', 'last_seen_at': now.toIso8601String(), 'current': true},
  {'id': 'px', 'name': 'Google Pixel 10 Pro', 'platform': 'android', 'app_version': '0.7.0',
   'last_seen_at': now.subtract(const Duration(hours: 2)).toIso8601String(), 'last_backup_at': now.subtract(const Duration(hours: 5)).toIso8601String()},
  {'id': 'old', 'name': 'Old phone', 'platform': 'android', 'revoked_at': now.subtract(const Duration(days: 3)).toIso8601String()},
];

void main() {
  test('device JSON: platform, version, current, removed; lenient about gaps', () {
    final d = DeviceItem.fromJson(rows[1]);
    expect(d.platform, 'android');
    expect(d.current, false);
    expect(d.removed, false);
    expect(d.lastBackupAt, isNotNull);
    expect(DeviceItem.fromJson(rows[2]).removed, true);
    expect(DeviceItem.fromJson({}).name, 'Device');
  });

  testWidgets('lists active devices, marks this one, hides removed ones until asked', (t) async {
    final api = FakeApi(rows);
    final controls = Controls(api, AppLock(), onChanged: () async {}, onSignedOut: (_) {});
    await t.pumpWidget(MaterialApp(home: DevicesScreen(controls: controls)));
    await t.pumpAndSettle();
    expect(find.text('Traebake'), findsOneWidget);
    expect(find.text('This device'), findsOneWidget);
    expect(find.text('Google Pixel 10 Pro'), findsOneWidget);
    expect(find.textContaining('backup 5 h ago'), findsOneWidget);
    expect(find.text('Old phone'), findsNothing);
    expect(find.byTooltip('Remove'), findsOneWidget, reason: 'the Pixel only: not this device, not a removed one');
    await t.tap(find.text('Show 1 removed device'));
    await t.pumpAndSettle();
    expect(find.text('Old phone'), findsOneWidget);
  });
}
