import 'dart:convert';
import 'package:http/http.dart' as http;
import 'auth.dart';
import 'config.dart';
import 'backup.dart';
import 'models.dart';

/// PrivateNexus /api/mobile. Every call carries the Keycloak access token and this device's id; PN checks both and
/// applies the user's own roles. A removed (revoked) device is signed out on its next call.
class Api {
  Api(this.auth, {http.Client? client, this.appVersion = ''}) : _http = client ?? http.Client();
  final AuthService auth;
  final http.Client _http;
  final String appVersion;

  Future<Map<String, String>> _headers({bool device = true}) async => {
        'Authorization': 'Bearer ${await auth.accessToken()}',
        'Accept': 'application/json',
        'Content-Type': 'application/json',
        if (device) 'X-PN-Device': (await auth.deviceId) ?? '',
        'X-PN-App-Version': appVersion,
      };

  Future<Map<String, dynamic>> _check(http.Response r) async {
    Map<String, dynamic> body;
    try { body = jsonDecode(r.body) as Map<String, dynamic>; } catch (_) { body = {'error': 'Unexpected answer from PrivateNexus (HTTP ${r.statusCode})'}; }
    if (r.statusCode == 401 && (body['code'] == 'device_revoked' || body['code'] == 'device_unknown')) {
      await auth.signOutLocal(forgetDevice: true);
      throw SignedOut(body['error']?.toString() ?? 'This device was removed');
    }
    if (r.statusCode == 403) throw ApiError('Your account has no PrivateNexus role yet -- ask an admin');
    if (r.statusCode >= 400 || body['ok'] == false) throw ApiError(body['error']?.toString() ?? 'HTTP ${r.statusCode}');
    return body;
  }

  Future<void> registerDevice({required String name, required String platform}) async {
    final r = await _http.post(Uri.parse('${AppConfig.pnBaseUrl}/api/mobile/devices/register'),
        headers: await _headers(device: false), body: jsonEncode({'name': name, 'platform': platform, 'app_version': appVersion}));
    final b = await _check(r);
    await auth.setDeviceId((b['device'] as Map)['id'] as String);
  }

  Future<Summary> summary() async {
    final r = await _http.get(Uri.parse('${AppConfig.pnBaseUrl}/api/mobile/summary'), headers: await _headers());
    return Summary.fromJson(await _check(r));
  }

  Uri _u(String p) => Uri.parse('${AppConfig.pnBaseUrl}$p');

  /// 0.6.0: the panic button. Not via [_check]: in a panic a 401 must not trigger the normal sign-out flow first,
  /// and the caller wants PN's per-step answer even when one step failed.
  Future<Map<String, dynamic>> panic({required bool test}) async {
    final r = await _http.post(_u('/api/mobile/panic'), headers: await _headers(), body: jsonEncode({'test': test}));
    final b = jsonDecode(r.body) as Map<String, dynamic>;
    if (r.statusCode >= 400 && b['alert'] == null) throw ApiError(b['error']?.toString() ?? 'HTTP ${r.statusCode}');
    return b;
  }

  // ---- phase 1: controls. Each call is PN's own route; PN's role checks, action policy and audit decide. ----
  Future<List<ServiceItem>> services() async =>
      (((await _check(await _http.get(_u('/api/mobile/services'), headers: await _headers())))['services'] as List?) ?? [])
          .map((s) => ServiceItem.fromJson(s as Map)).toList();

  /// Restart through the action policy. Returns a plain sentence for the user.
  Future<ActionResult> restart(ServiceItem s, {bool force = false}) async {
    final r = await _http.post(_u('/api/actions/run/v2'), headers: await _headers(),
        body: jsonEncode({'action': 'restart', 'containerId': s.container, 'service_id': s.id, 'force': force}));
    Map<String, dynamic> b;
    try { b = jsonDecode(r.body) as Map<String, dynamic>; } catch (_) { b = {}; }
    if (r.statusCode == 409 && b['blast_radius'] == true) {
      final deps = ((b['hard_deps'] as List?) ?? []).map((d) => d is Map ? '${d['name'] ?? d['slug'] ?? d}' : '$d').join(', ');
      return ActionResult(false, '${s.name} has services that depend on it${deps.isEmpty ? '' : ': $deps'}. Restart anyway?', needsForce: true);
    }
    if (r.statusCode == 202 && b['queued'] == true) return ActionResult(true, 'Needs approval: queued as request #${b['requestId']}.');
    final body = await _check(r);
    return ActionResult(true, '${s.name} restarted.${body['message'] != null ? ' ${body['message']}' : ''}');
  }

  Future<List<ApprovalRequest>> approvals() async =>
      (((await _check(await _http.get(_u('/api/actions/requests?status=pending'), headers: await _headers())))['requests'] as List?) ?? [])
          .map((r) => ApprovalRequest.fromJson(r as Map)).toList();
  Future<void> decide(String id, bool approve) async =>
      _check(await _http.post(_u('/api/actions/requests/$id/${approve ? 'approve' : 'reject'}'), headers: await _headers(), body: '{}'));

  Future<void> silence(String alertId, int hours, String reason) async => _check(await _http.post(_u('/api/alerts/silences'),
      headers: await _headers(), body: jsonEncode({'alert_id': alertId, 'hours': hours, 'reason': reason})));
  Future<void> unsilence(String silenceId) async =>
      _check(await _http.delete(_u('/api/alerts/silences/$silenceId'), headers: await _headers()));

  Future<void> signal(String id, String what) async =>   // what = ack | resolve
      _check(await _http.post(_u('/api/intelligence/signals/$id/$what'), headers: await _headers(), body: '{}'));

  Future<List<AppUpdate>> appUpdates() async =>
      (((await _check(await _http.get(_u('/api/catalogue/deployments'), headers: await _headers())))['deployments'] as List?) ?? [])
          .map((d) => AppUpdate.fromJson(d as Map)).where((u) => u.newerImages > 0 || u.newerVersions > 0).toList();
  /// Same-version newer images only; version bumps (majors need the release notes) stay on the web.
  Future<void> upgrade(AppUpdate u) async =>
      _check(await _http.post(_u('/api/catalogue/deployments/${u.requestId}/upgrade'), headers: await _headers(), body: '{}'));

  /// Phase 2a: report a backup run to PN (Admin -> Devices shows it; PN alerts if the phone goes quiet).
  Future<void> backupReport(Map<Category, CategoryResult> results) async => _check(await _http.post(_u('/api/mobile/devices/backup-report'),
      headers: await _headers(), body: jsonEncode({'categories': results.map((k, v) => MapEntry(k.name, v.toJson()))})));

  Future<Map<String, dynamic>> me() async =>
      _check(await _http.get(Uri.parse('${AppConfig.pnBaseUrl}/api/mobile/me'), headers: await _headers()));

  /// The signed-in user's own devices; [DeviceItem.current] marks this one.
  Future<List<DeviceItem>> devices() async {
    final b = await _check(await _http.get(_u('/api/mobile/devices'), headers: await _headers()));
    return [for (final d in (b['devices'] as List? ?? [])) DeviceItem.fromJson(d as Map)];
  }

  /// Remove another of the user's devices (a lost phone, an old PC). PN only removes the user's own devices.
  Future<void> removeDevice(String id) async => _check(await _http.delete(_u('/api/mobile/devices/$id'), headers: await _headers()));

  /// Remove THIS device (sign-out that also cuts the device off in PN).
  Future<void> removeThisDevice() async {
    final id = await auth.deviceId;
    if (id == null) return;
    try {
      await _http.delete(Uri.parse('${AppConfig.pnBaseUrl}/api/mobile/devices/$id'), headers: await _headers());
    } catch (_) {/* signing out locally anyway */}
  }
}

class ActionResult {
  final bool ok, needsForce;
  final String message;
  ActionResult(this.ok, this.message, {this.needsForce = false});
}

class ApiError implements Exception {
  final String message;
  ApiError(this.message);
  @override
  String toString() => message;
}
