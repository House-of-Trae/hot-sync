import 'dart:io';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:hot_sync/hsb.dart';

void main() {
  final key = Hsb.newKey();
  final small = Uint8List.fromList('Hello from HoT Sync — £ €'.codeUnits.map((c) => c & 0xff).toList());
  final big = Uint8List.fromList(List.generate((2.5 * (1 << 20)).toInt(), (i) => (i * 31 + 7) & 0xff));

  test('round trip, small and multi-chunk', () async {
    expect(await Hsb.decrypt(key, await Hsb.encrypt(key, small)), small);
    expect(await Hsb.decrypt(key, await Hsb.encrypt(key, big)), big);
    expect(await Hsb.decrypt(key, await Hsb.encrypt(key, [])), isEmpty);
  });
  test('tampering, truncation and wrong key fail', () async {
    final enc = await Hsb.encrypt(key, big);
    final t = Uint8List.fromList(enc)..[100] ^= 1;
    await expectLater(Hsb.decrypt(key, t), throwsA(anything));
    final cut = enc.sublist(0, 21 + (1 << 20) + 16);   // first chunk only: not flagged last -> must fail
    await expectLater(Hsb.decrypt(key, cut), throwsA(anything));
    await expectLater(Hsb.decrypt(Hsb.newKey(), enc), throwsA(anything));
  });
  test('recovery code round trip and typo detection', () {
    final code = Hsb.recoveryCode(key);
    expect(code.split('-').length, 14);
    expect(Hsb.keyFromCode(code), key);
    expect(Hsb.keyFromCode(code.toLowerCase().replaceAll('-', ' ')), key);
    final typo = code.replaceRange(0, 1, code[0] == 'A' ? 'B' : 'A');
    expect(Hsb.keyFromCode(typo), isNull);
  });
  test('streamed file encryption = same format, exact length, any size', () async {
    final d = Directory.systemTemp.createTempSync('hsb');
    for (final n in [0, 1, Hsb.chunkSize - 1, Hsb.chunkSize, Hsb.chunkSize + 1, 3 * Hsb.chunkSize + 77]) {
      final plain = Uint8List.fromList(List.generate(n, (i) => (i * 31 + 7) & 0xff));
      final f = File('${d.path}/f$n')..writeAsBytesSync(plain);
      final enc = (await Hsb.encryptFile(key, f, n).toList()).expand((c) => c).toList();
      expect(enc.length, Hsb.encryptedLength(n), reason: 'length for $n');
      expect(await Hsb.decrypt(key, enc), plain, reason: 'round trip for $n');
    }
    final f = File('${d.path}/shrinks')..writeAsBytesSync(List.filled(10, 1));
    await expectLater(Hsb.encryptFile(key, f, 20).toList(), throwsA(isA<FileSystemException>()));
    d.deleteSync(recursive: true);
  });
  test('writes vectors for the Python decryptor', () async {
    final d = Directory('build/hsb_vectors')..createSync(recursive: true);
    File('${d.path}/code.txt').writeAsStringSync(Hsb.recoveryCode(key));
    File('${d.path}/small.bin').writeAsBytesSync(small);
    File('${d.path}/small.bin.hsb').writeAsBytesSync(await Hsb.encrypt(key, small));
    File('${d.path}/big.bin').writeAsBytesSync(big);
    File('${d.path}/big.bin.hsb').writeAsBytesSync(await Hsb.encrypt(key, big));
  });
}
