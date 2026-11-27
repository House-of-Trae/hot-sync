import 'dart:convert';
import 'package:http/http.dart' as http;
import 'auth.dart';
import 'config.dart';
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
      await auth.signOutLocal();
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

  Future<Map<String, dynamic>> me() async =>
      _check(await _http.get(Uri.parse('${AppConfig.pnBaseUrl}/api/mobile/me'), headers: await _headers()));

  /// Remove THIS device (sign-out that also cuts the device off in PN).
  Future<void> removeThisDevice() async {
    final id = await auth.deviceId;
    if (id == null) return;
    try {
      await _http.delete(Uri.parse('${AppConfig.pnBaseUrl}/api/mobile/devices/$id'), headers: await _headers());
    } catch (_) {/* signing out locally anyway */}
  }
}

class ApiError implements Exception {
  final String message;
  ApiError(this.message);
  @override
  String toString() => message;
}
