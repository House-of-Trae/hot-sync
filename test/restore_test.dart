import 'dart:io';
import 'dart:math';
import 'dart:typed_data';
import 'package:flutter_test/flutter_test.dart';
import 'package:hot_sync/hsb.dart';
import 'package:hot_sync/restore.dart';

Stream<List<int>> pieces(List<int> b, int size) async* {
  for (var i = 0; i < b.length; i += size) { yield b.sublist(i, min(i + size, b.length)); }
}

void main() {
  final key = Hsb.newKey();
  final d = Directory.systemTemp.createTempSync('hsr');
  tearDownAll(() => d.deleteSync(recursive: true));

  test('streamed decrypt: every size near a chunk boundary, any network piece size', () async {
    for (final n in [0, 1, Hsb.chunkSize - 1, Hsb.chunkSize, Hsb.chunkSize + 1, 2 * Hsb.chunkSize, 2 * Hsb.chunkSize + 9]) {
      final plain = Uint8List.fromList(List.generate(n, (i) => (i * 13 + 5) & 0xff));
      final enc = await Hsb.encrypt(key, plain);
      for (final p in [7, 65536, 1 << 21]) {
        final out = File('${d.path}/o$n-$p');
        expect(await Hsb.decryptToFile(key, pieces(enc, p), out), n);
        expect(out.readAsBytesSync(), plain, reason: 'size $n pieces $p');
      }
    }
  });

  test('streamed decrypt refuses truncation, a dropped chunk and the wrong key, leaving no file', () async {
    final plain = Uint8List.fromList(List.generate(3 * Hsb.chunkSize + 3, (i) => i & 0xff));
    final enc = await Hsb.encrypt(key, plain);
    final frame = Hsb.chunkSize + 16;
    final cases = {
      'truncated at a chunk edge': enc.sublist(0, 21 + 2 * frame),
      'truncated mid-chunk': enc.sublist(0, enc.length - 5),
      'chunk dropped': [...enc.sublist(0, 21 + frame), ...enc.sublist(21 + 2 * frame)],
    };
    for (final e in cases.entries) {
      final out = File('${d.path}/bad');
      await expectLater(Hsb.decryptToFile(key, pieces(e.value, 65536), out), throwsA(anything), reason: e.key);
      expect(out.existsSync() || File('${out.path}.part').existsSync(), false, reason: e.key);
    }
    await expectLater(Hsb.decryptToFile(Hsb.newKey(), pieces(enc, 65536), File('${d.path}/bad')), throwsA(anything));
  });

  test('calendar: parses what the phone writes (timed, all-day, repeating, escapes)', () {
    const ics = 'BEGIN:VCALENDAR\r\nVERSION:2.0\r\nPRODID:-//House of Trae//HoT Sync//EN\r\n'
        'BEGIN:VEVENT\r\nUID:a1@google.com\r\nDTSTAMP:20261128T050000Z\r\nDTSTART:20261201T093000Z\r\nDTEND:20261201T103000Z\r\n'
        'SUMMARY:Dentist\\, Bournemouth\r\nLOCATION:Old Christchurch Rd\\; 2nd floor\r\nDESCRIPTION:Line one\\nLine two\r\nCATEGORIES:Personal\r\nEND:VEVENT\r\n'
        'BEGIN:VEVENT\r\nUID:hotsync-7\r\nDTSTAMP:20261128T050000Z\r\nDTSTART;VALUE=DATE:20261225\r\nDTEND;VALUE=DATE:20261226\r\nSUMMARY:Christmas\r\nEND:VEVENT\r\n'
        'BEGIN:VEVENT\r\nUID:r1\r\nDTSTAMP:20261128T050000Z\r\nDTSTART:20261130T080000Z\r\nDTEND:20261130T083000Z\r\nRRULE:FREQ=WEEKLY;BYDAY=MO\r\nSUMMARY:Standup\r\nEND:VEVENT\r\n'
        'BEGIN:VEVENT\r\nUID:no-start\r\nSUMMARY:broken\r\nEND:VEVENT\r\nEND:VCALENDAR\r\n';
    final e = parseIcs(ics);
    expect(e.length, 3);
    expect(e[0]['title'], 'Dentist, Bournemouth');
    expect(e[0]['location'], 'Old Christchurch Rd; 2nd floor');
    expect(e[0]['description'], 'Line one\nLine two');
    expect(e[0]['start'], DateTime.utc(2026, 12, 1, 9, 30).millisecondsSinceEpoch);
    expect(e[0]['end'], DateTime.utc(2026, 12, 1, 10, 30).millisecondsSinceEpoch);
    expect(e[1]['allDay'], true);
    expect(e[1]['start'], DateTime.utc(2026, 12, 25).millisecondsSinceEpoch);
    expect(e[2]['rrule'], 'FREQ=WEEKLY;BYDAY=MO');
    expect(e[2]['duration'], 'P1800S');
    expect(e[2].containsKey('end'), false);
  });

  test('snapshot names give the backup time', () {
    expect(stampTime('2026-11-28_0410Z.json.hsb'), DateTime.utc(2026, 11, 28, 4, 10).toLocal());
    expect(stampTime('manifest.json.hsb'), isNull);
  });
}
