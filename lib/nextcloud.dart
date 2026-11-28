import 'dart:io';
import 'dart:async';
import 'dart:convert';
import 'dart:typed_data';
import 'package:http/http.dart' as http;

/// Nextcloud for HoT Sync backups: Login Flow v2 (the user signs in in the browser; Nextcloud gives this app its own
/// app password, revocable under Settings -> Security) and plain WebDAV.
class NextcloudLogin {
  final String loginUrl, pollEndpoint, pollToken;
  NextcloudLogin(this.loginUrl, this.pollEndpoint, this.pollToken);
}

class NextcloudAccount {
  final String server, user, appPassword;
  NextcloudAccount(this.server, this.user, this.appPassword);
  Map<String, String> toJson() => {'server': server, 'user': user, 'appPassword': appPassword};
  static NextcloudAccount? fromJson(Map? j) =>
      j == null || j['server'] == null ? null : NextcloudAccount('${j['server']}', '${j['user']}', '${j['appPassword']}');
}

class Nextcloud {
  Nextcloud(this.account, {http.Client? client}) : _http = client ?? http.Client();
  final NextcloudAccount account;
  final http.Client _http;
  static const ua = 'HoT Sync';

  static Future<NextcloudLogin> startLogin(String server, {http.Client? client}) async {
    final c = client ?? http.Client();
    final r = await c.post(Uri.parse('$server/index.php/login/v2'), headers: {'User-Agent': ua});
    if (r.statusCode != 200) throw Exception('Nextcloud did not start a sign-in (HTTP ${r.statusCode})');
    final j = jsonDecode(r.body) as Map;
    return NextcloudLogin('${j['login']}', '${j['poll']['endpoint']}', '${j['poll']['token']}');
  }

  /// Poll until the user finished signing in (null while still waiting).
  static Future<NextcloudAccount?> poll(NextcloudLogin l, {http.Client? client}) async {
    final c = client ?? http.Client();
    final r = await c.post(Uri.parse(l.pollEndpoint), headers: {'User-Agent': ua}, body: {'token': l.pollToken});
    if (r.statusCode == 404) return null;
    if (r.statusCode != 200) throw Exception('Nextcloud sign-in failed (HTTP ${r.statusCode})');
    final j = jsonDecode(r.body) as Map;
    return NextcloudAccount('${j['server']}', '${j['loginName']}', '${j['appPassword']}');
  }

  Map<String, String> get _auth => {
        'Authorization': 'Basic ${base64Encode(utf8.encode('${account.user}:${account.appPassword}'))}',
        'User-Agent': ua,
      };
  Uri _dav(String path) => Uri.parse('${account.server}/remote.php/dav/files/${Uri.encodeComponent(account.user)}/'
      '${path.split('/').where((p) => p.isNotEmpty).map(Uri.encodeComponent).join('/')}');

  /// 0.5.2: retry a request on a passing problem (connection dropped, timeout, Nextcloud 5xx): 3 tries, 2 s then 8 s.
  /// Every request here is idempotent (same MKCOL/PUT/GET/PROPFIND/DELETE again gives the same result).
  static Future<T> retry<T>(Future<T> Function() f, {int tries = 3}) async {
    for (var i = 1;; i++) {
      try {
        return await f();
      } catch (e) {
        final passing = e is SocketException || e is TimeoutException || e is HttpException || e is http.ClientException ||
            e is HandshakeException || RegExp(r'HTTP 5(?!07)\d\d').hasMatch('$e');
        if (!passing || i >= tries) rethrow;
        await Future.delayed(Duration(seconds: i == 1 ? 2 : 8));
      }
    }
  }

  static const _t = Duration(minutes: 2);

  Future<void> _ok(http.BaseResponse r, String what, [List<int> also = const []]) async {
    if (r.statusCode >= 200 && r.statusCode < 300 || also.contains(r.statusCode)) return;
    throw Exception('Nextcloud $what failed (HTTP ${r.statusCode})');
  }

  /// Create every folder on the way (405 = already there).
  Future<void> mkdirs(String path) async {
    var cur = '';
    for (final p in path.split('/').where((p) => p.isNotEmpty)) {
      cur = '$cur/$p';
      await retry(() async {
        final r = await _http.send(http.Request('MKCOL', _dav(cur))..headers.addAll(_auth)).timeout(_t);
        await r.stream.drain<void>();
        await _ok(r, 'create folder', [405]);
      });
    }
  }

  Future<void> put(String path, Uint8List data) async {
    await retry(() async {
      final r = await _http.put(_dav(path), headers: {..._auth, 'Content-Type': 'application/octet-stream'}, body: data).timeout(_t * 3);
      await _ok(r, 'upload');
    });
  }

  /// Streamed upload with a known length (large files never sit in memory; back-pressure via addStream).
  /// [body] is called again for each try (a stream can only be read once).
  Future<void> putStream(String path, Stream<List<int>> Function() body, int length) => retry(() => _putStream(path, body(), length));

  Future<void> _putStream(String path, Stream<List<int>> body, int length) async {
    final req = http.StreamedRequest('PUT', _dav(path))
      ..contentLength = length
      ..headers.addAll({..._auth, 'Content-Type': 'application/octet-stream'});
    Object? bodyErr;
    final pump = req.sink.addStream(body).then((_) => req.sink.close(), onError: (Object e) { bodyErr = e; req.sink.addError(e); req.sink.close(); });
    final r = await _http.send(req);
    await r.stream.drain<void>();
    await pump;
    if (bodyErr != null) throw Exception(bodyErr.toString().replaceFirst('FileSystemException: ', ''));
    await _ok(r, 'upload');
  }

  Future<Uint8List> get(String path) async {
    return retry(() async {
      final r = await _http.get(_dav(path), headers: _auth).timeout(_t * 3);
      await _ok(r, 'download');
      return r.bodyBytes;
    });
  }

  /// Streamed download (large restored files never sit in memory).
  Future<Stream<List<int>>> getStream(String path) async {
    final r = await _http.send(http.Request('GET', _dav(path))..headers.addAll(_auth));
    if (r.statusCode < 200 || r.statusCode >= 300) { await r.stream.drain<void>(); await _ok(r, 'download'); }
    return r.stream;
  }

  /// Sub-folder names directly in a folder.
  Future<List<String>> listDirs(String path) async {
    final req = http.Request('PROPFIND', _dav(path))..headers.addAll({..._auth, 'Depth': '1', 'Content-Type': 'application/xml'})
      ..body = '<?xml version="1.0"?><d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/></d:prop></d:propfind>';
    final r = await retry(() async {
      final x = await http.Response.fromStream(await _http.send(req.copy()).timeout(_t));
      if (x.statusCode != 404) await _ok(x, 'list');
      return x;
    });
    if (r.statusCode == 404) return [];
    final hrefs = RegExp(r'<d:href>([^<]+)</d:href>').allMatches(r.body).map((m) => Uri.decodeComponent(m.group(1)!)).toList();
    return hrefs.skip(1).where((h) => h.endsWith('/')).map((h) => h.substring(0, h.length - 1).split('/').last).where((n) => n.isNotEmpty).toList();
  }

  /// File names directly in a folder (PROPFIND depth 1).
  Future<List<String>> list(String path) async {
    final req = http.Request('PROPFIND', _dav(path))..headers.addAll({..._auth, 'Depth': '1', 'Content-Type': 'application/xml'})
      ..body = '<?xml version="1.0"?><d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/></d:prop></d:propfind>';
    final r = await retry(() async {
      final x = await http.Response.fromStream(await _http.send(req.copy()).timeout(_t));
      if (x.statusCode != 404) await _ok(x, 'list');
      return x;
    });
    if (r.statusCode == 404) return [];
    final names = RegExp(r'<d:href>([^<]+)</d:href>').allMatches(r.body).map((m) => Uri.decodeComponent(m.group(1)!)).toList();
    return names.skip(1).map((h) => h.endsWith('/') ? '' : h.split('/').last).where((n) => n.isNotEmpty).toList();
  }

  Future<void> delete(String path) async {
    await retry(() async {
      final r = await _http.delete(_dav(path), headers: _auth).timeout(_t);
      await _ok(r, 'delete', [404]);
    });
  }

  /// Revoke this app password (sign out of Nextcloud from the app).
  Future<void> revoke() async {
    await _http.delete(Uri.parse('${account.server}/ocs/v2.php/core/apppassword'), headers: {..._auth, 'OCS-APIRequest': 'true'});
  }
}

extension on http.Request {
  /// A fresh copy (a sent request can't be sent again).
  http.Request copy() => http.Request(method, url)..headers.addAll(headers)..bodyBytes = bodyBytes;
}
