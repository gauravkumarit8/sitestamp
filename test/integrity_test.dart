import 'dart:io';

import 'package:crypto/crypto.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:sitestamp/models/library_item.dart';
import 'package:sitestamp/models/stamp_data.dart';
import 'package:sitestamp/services/integrity_service.dart';
import 'package:sitestamp/services/photo_library.dart';

void main() {
  late Directory dir;

  setUp(() async => dir = await Directory.systemTemp.createTemp('integrity'));
  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  LibraryItem item(String id, String path, String hash) => LibraryItem(
        id: id,
        path: path,
        data: StampData(time: DateTime(2026, 10, 28), memo: ''),
        sha256: hash,
      );

  group('IntegrityService', () {
    test('unchanged, modified, missing and no-fingerprint', () async {
      final f = File('${dir.path}/a.jpg')..writeAsBytesSync([1, 2, 3, 4]);
      final good = sha256.convert([1, 2, 3, 4]).toString();

      expect(await IntegrityService.check(item('1', f.path, good)),
          IntegrityStatus.unchanged);
      // hash comparison ignores upper/lower case
      expect(await IntegrityService.check(item('1', f.path, good.toUpperCase())),
          IntegrityStatus.unchanged);
      expect(await IntegrityService.check(item('2', f.path, 'deadbeef')),
          IntegrityStatus.modified);
      expect(await IntegrityService.check(item('3', f.path, '')),
          IntegrityStatus.noFingerprint);
      expect(
          await IntegrityService.check(
              item('4', '${dir.path}/gone.jpg', good)),
          IntegrityStatus.missing);
    });

    test('an edited file is detected', () async {
      final f = File('${dir.path}/b.jpg')..writeAsBytesSync([9, 9, 9]);
      final hash = sha256.convert([9, 9, 9]).toString();
      f.writeAsBytesSync([9, 9, 8]); // someone edits the photo
      expect(await IntegrityService.check(item('1', f.path, hash)),
          IntegrityStatus.modified);
    });

    test('checkAll counts and clean flag', () async {
      final f = File('${dir.path}/c.jpg')..writeAsBytesSync([5]);
      final good = sha256.convert([5]).toString();
      final ok = await IntegrityService.checkAll([
        item('1', f.path, good),
        item('2', f.path, ''),
      ]);
      expect(ok.total, 2);
      expect(ok.count(IntegrityStatus.unchanged), 1);
      expect(ok.count(IntegrityStatus.noFingerprint), 1);
      expect(ok.clean, isTrue);

      final bad = await IntegrityService.checkAll([item('1', f.path, 'x')]);
      expect(bad.clean, isFalse);
    });
  });

  group('PhotoLibrary.cleanupStale', () {
    test('removes only old leftovers, never complete or fresh files', () async {
      final libDir = Directory('${dir.path}/lib')..createSync();
      final old = DateTime.now().subtract(const Duration(days: 2));

      final oldTmp = File('${libDir.path}/1.json.tmp')..writeAsStringSync('{');
      final oldOrphan = File('${libDir.path}/2.jpg')..writeAsBytesSync([1]);
      final freshOrphan = File('${libDir.path}/3.jpg')..writeAsBytesSync([1]);
      final completeJpg = File('${libDir.path}/4.jpg')..writeAsBytesSync([1]);
      final completeJson = File('${libDir.path}/4.json')..writeAsStringSync('{}');
      oldTmp.setLastModifiedSync(old);
      oldOrphan.setLastModifiedSync(old);
      completeJpg.setLastModifiedSync(old);
      completeJson.setLastModifiedSync(old);

      final removed = await PhotoLibrary(directory: libDir).cleanupStale();

      expect(removed, 2);
      expect(oldTmp.existsSync(), isFalse);
      expect(oldOrphan.existsSync(), isFalse);
      expect(freshOrphan.existsSync(), isTrue); // maybe being saved right now
      expect(completeJpg.existsSync(), isTrue);
      expect(completeJson.existsSync(), isTrue);
    });
  });

  group('low accuracy warning', () {
    StampData at(double acc) => StampData(
          time: DateTime(2026, 10, 28),
          memo: '',
          latitude: 26.1,
          longitude: 85.9,
          accuracy: acc,
        );

    test('shown above 100 m only', () {
      const warning = 'WARNING: low GPS accuracy - location may be off';
      expect(at(150).toLines(), contains(warning));
      expect(at(100).toLines(), isNot(contains(warning)));
      expect(at(5).toLines(), isNot(contains(warning)));
    });
  });
}
