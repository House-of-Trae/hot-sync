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
  test('writes vectors for the Python decryptor', () async {
    final d = Directory('build/hsb_vectors')..createSync(recursive: true);
    File('${d.path}/code.txt').writeAsStringSync(Hsb.recoveryCode(key));
    File('${d.path}/small.bin').writeAsBytesSync(small);
    File('${d.path}/small.bin.hsb').writeAsBytesSync(await Hsb.encrypt(key, small));
    File('${d.path}/big.bin').writeAsBytesSync(big);
    File('${d.path}/big.bin.hsb').writeAsBytesSync(await Hsb.encrypt(key, big));
  });
}
