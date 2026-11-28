import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:cryptography/cryptography.dart';

/// HSB1 -- HoT Sync backup encryption (phase 2a, 2026-11-27).
/// File  = "HSB1" | version (1 byte = 1) | chunk size (uint32 BE) | base nonce (12 bytes) | chunk* ;
/// chunk = AES-256-GCM(plaintext slice) ciphertext || 16-byte tag, nonce = base nonce XOR (chunk index, uint32 BE in
/// the last 4 bytes), AAD = chunk index (uint32 BE) || last flag (1 byte). The last chunk is flagged, so reordering,
/// dropping or truncating chunks makes decryption fail. Key: 32 random bytes made on the phone, never leaves it except
/// as the recovery code the user writes down. tools/hsb_decrypt.py decrypts the same format.
class Hsb {
  static const magic = [0x48, 0x53, 0x42, 0x31]; // "HSB1"
  static const chunkSize = 1 << 20;
  static final _aes = AesGcm.with256bits();

  static Uint8List newKey() {
    final r = Random.secure();
    return Uint8List.fromList(List.generate(32, (_) => r.nextInt(256)));
  }

  static List<int> _nonce(List<int> base, int i) {
    final n = List<int>.from(base);
    for (var k = 0; k < 4; k++) { n[8 + k] ^= (i >> (8 * (3 - k))) & 0xff; }
    return n;
  }

  static List<int> _aad(int i, bool last) => [(i >> 24) & 0xff, (i >> 16) & 0xff, (i >> 8) & 0xff, i & 0xff, last ? 1 : 0];

  static Future<Uint8List> encrypt(List<int> key, List<int> plain) async {
    final sk = SecretKey(key);
    final r = Random.secure();
    final base = List<int>.generate(12, (_) => r.nextInt(256));
    final out = BytesBuilder(copy: false)
      ..add(magic)
      ..addByte(1)
      ..add([(chunkSize >> 24) & 0xff, (chunkSize >> 16) & 0xff, (chunkSize >> 8) & 0xff, chunkSize & 0xff])
      ..add(base);
    final n = plain.isEmpty ? 1 : (plain.length + chunkSize - 1) ~/ chunkSize;
    for (var i = 0; i < n; i++) {
      final part = plain.sublist(i * chunkSize, min((i + 1) * chunkSize, plain.length));
      final box = await _aes.encrypt(part, secretKey: sk, nonce: _nonce(base, i), aad: _aad(i, i == n - 1));
      out..add(box.cipherText)..add(box.mac.bytes);
    }
    return out.takeBytes();
  }

  /// Size of the HSB1 file for [n] plaintext bytes (header 21 + 16-byte tag per chunk; an empty file is one chunk).
  static int encryptedLength(int n) => 21 + (n == 0 ? 1 : (n + chunkSize - 1) ~/ chunkSize) * 16 + n;

  /// Phase 2b: encrypt a file chunk by chunk as a stream (1 MiB in memory at a time), same format as [encrypt].
  /// Reads exactly [size] bytes; a file that shrinks meanwhile fails rather than producing a short backup.
  static Stream<List<int>> encryptFile(List<int> key, File f, int size) async* {
    final sk = SecretKey(key);
    final r = Random.secure();
    final base = List<int>.generate(12, (_) => r.nextInt(256));
    yield [...magic, 1, (chunkSize >> 24) & 0xff, (chunkSize >> 16) & 0xff, (chunkSize >> 8) & 0xff, chunkSize & 0xff, ...base];
    final n = size == 0 ? 1 : (size + chunkSize - 1) ~/ chunkSize;
    final raf = await f.open();
    try {
      for (var i = 0; i < n; i++) {
        final want = min(chunkSize, size - i * chunkSize);
        final part = await raf.read(want);
        if (part.length != want) throw const FileSystemException('file changed while it was being backed up');
        final box = await _aes.encrypt(part, secretKey: sk, nonce: _nonce(base, i), aad: _aad(i, i == n - 1));
        yield box.cipherText;
        yield box.mac.bytes;
      }
    } finally {
      await raf.close();
    }
  }

  /// Phase 3: decrypt a stream (e.g. a Nextcloud download) straight into [out], 1 MiB at a time. Returns bytes written.
  /// Like [decrypt], any tampering, reordering or truncation throws (and the partial output is removed).
  static Future<int> decryptToFile(List<int> key, Stream<List<int>> src, File out) async {
    final sk = SecretKey(key);
    final buf = BytesBuilder(copy: false);
    List<int> pending = const [];
    var cs = 0, i = 0, written = 0;
    List<int>? base;
    final tmp = File('${out.path}.part');
    final sink = tmp.openWrite();
    Future<void> frame(List<int> f, bool last) async {
      if (f.length < 16) throw const FormatException('Truncated HSB1 file');
      final plain = await _aes.decrypt(SecretBox(f.sublist(0, f.length - 16), nonce: _nonce(base!, i), mac: Mac(f.sublist(f.length - 16))),
          secretKey: sk, aad: _aad(i, last));
      sink.add(plain); written += plain.length; i++;
    }
    try {
      await for (final c in src) {
        buf.add(c);
        if (base == null) {
          if (buf.length < 21) continue;
          final h = buf.takeBytes();
          if (h[0] != magic[0] || h[1] != magic[1] || h[2] != magic[2] || h[3] != magic[3] || h[4] != 1) throw const FormatException('Not an HSB1 file');
          cs = (h[5] << 24) | (h[6] << 16) | (h[7] << 8) | h[8];
          base = h.sublist(9, 21);
          buf.add(h.sublist(21));
        }
        // Keep the last full frame back: only the end of the stream tells us which frame is the last one.
        if (buf.length > cs + 16) {
          final all = [...pending, ...buf.takeBytes()];
          var pos = 0;
          while (all.length - pos > cs + 16) { await frame(all.sublist(pos, pos + cs + 16), false); pos += cs + 16; }
          pending = all.sublist(pos);
        }
      }
      if (base == null) throw const FormatException('Not an HSB1 file');
      final rest = [...pending, ...buf.takeBytes()];   // up to two frames can still be here
      var pos = 0;
      while (rest.length - pos > cs + 16) { await frame(rest.sublist(pos, pos + cs + 16), false); pos += cs + 16; }
      await frame(rest.sublist(pos), true);
      await sink.close();
      await tmp.rename(out.path);
      return written;
    } catch (_) {
      await sink.close();
      if (await tmp.exists()) await tmp.delete();
      rethrow;
    }
  }

  static Future<Uint8List> decrypt(List<int> key, List<int> data) async {
    if (data.length < 21 || data[0] != magic[0] || data[1] != magic[1] || data[2] != magic[2] || data[3] != magic[3] || data[4] != 1) {
      throw const FormatException('Not an HSB1 file');
    }
    final cs = (data[5] << 24) | (data[6] << 16) | (data[7] << 8) | data[8];
    final base = data.sublist(9, 21);
    final sk = SecretKey(key);
    final out = BytesBuilder(copy: false);
    var pos = 21, i = 0;
    while (pos < data.length) {
      final end = min(pos + cs + 16, data.length);
      final last = end == data.length;
      final ct = data.sublist(pos, end - 16), tag = data.sublist(end - 16, end);
      out.add(await _aes.decrypt(SecretBox(ct, nonce: _nonce(base, i), mac: Mac(tag)), secretKey: sk, aad: _aad(i, last)));
      pos = end; i++;
    }
    if (i == 0) throw const FormatException('Empty HSB1 file');
    return out.takeBytes();
  }

  // Recovery code: the 32-byte key in base32 (52 chars) + 4-char checksum, in groups of 4: "ABCD-EFGH-...".
  static const _alpha = 'ABCDEFGHIJKLMNOPQRSTUVWXYZ234567';
  static String recoveryCode(List<int> key) {
    final s = _b32(key) + _b32(_check(key)).substring(0, 4);
    return [for (var i = 0; i < s.length; i += 4) s.substring(i, min(i + 4, s.length))].join('-');
  }

  static Uint8List? keyFromCode(String code) {
    final s = code.toUpperCase().replaceAll(RegExp(r'[^A-Z2-7]'), '');
    if (s.length != 56) return null;
    final key = _unb32(s.substring(0, 52));
    if (key == null || key.length < 32) return null;
    final k = Uint8List.fromList(key.sublist(0, 32));
    return _b32(_check(k)).substring(0, 4) == s.substring(52) ? k : null;
  }

  static List<int> _check(List<int> key) {   // tiny non-cryptographic checksum for typos (Fletcher-16 over the key)
    var a = 0, b = 0;
    for (final x in key) { a = (a + x) % 255; b = (b + a) % 255; }
    return [b, a, (a ^ b) & 0xff];
  }

  static String _b32(List<int> bytes) {
    final sb = StringBuffer();
    var buf = 0, bits = 0;
    for (final x in bytes) {
      buf = (buf << 8) | x; bits += 8;
      while (bits >= 5) { sb.write(_alpha[(buf >> (bits - 5)) & 31]); bits -= 5; }
    }
    if (bits > 0) sb.write(_alpha[(buf << (5 - bits)) & 31]);
    return sb.toString();
  }

  static List<int>? _unb32(String s) {
    final out = <int>[];
    var buf = 0, bits = 0;
    for (final ch in s.split('')) {
      final v = _alpha.indexOf(ch);
      if (v < 0) return null;
      buf = (buf << 5) | v; bits += 5;
      if (bits >= 8) { out.add((buf >> (bits - 8)) & 0xff); bits -= 8; }
    }
    return out;
  }
}
