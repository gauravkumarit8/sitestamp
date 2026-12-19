import 'dart:io';

import 'package:flutter_test/flutter_test.dart';
import 'package:sitestamp/models/stamp_data.dart';
import 'package:sitestamp/services/photo_library.dart';

void main() {
  late Directory dir;
  late File source;

  setUp(() async {
    dir = await Directory.systemTemp.createTemp('lib_safety');
    source = File('${dir.path}/source.jpg')..writeAsBytesSync([1, 2, 3]);
  });

  tearDown(() async {
    if (await dir.exists()) await dir.delete(recursive: true);
  });

  test('add() leaves a complete .json and no leftover .tmp', () async {
    final lib = PhotoLibrary(directory: Directory('${dir.path}/lib'));
    final item = await lib.add(
      sourcePath: source.path,
      data: StampData(time: DateTime(2026, 10, 28), memo: 'ok'),
      sha256: 'abc',
    );
    expect(item, isNotNull);

    final names = Directory('${dir.path}/lib')
        .listSync()
        .map((e) => e.path.split(Platform.pathSeparator).last)
        .toList();
    expect(names.any((n) => n.endsWith('.json.tmp')), isFalse);
    expect(names.any((n) => n.endsWith('.json')), isTrue);

    final listed = await lib.list();
    expect(listed.length, 1);
    expect(listed.first.sha256, 'abc');
  });

  test('a corrupt sidecar or stray .tmp never breaks the list', () async {
    final libDir = Directory('${dir.path}/lib')..createSync();
    File('${libDir.path}/bad.jpg').writeAsBytesSync([9]);
    File('${libDir.path}/bad.json').writeAsStringSync('{not json');
    File('${libDir.path}/half.json.tmp').writeAsStringSync('{"x":');

    final lib = PhotoLibrary(directory: libDir);
    await lib.add(
      sourcePath: source.path,
      data: StampData(time: DateTime(2026, 10, 28), memo: 'good'),
    );
    final listed = await lib.list();
    expect(listed.length, 1);
    expect(listed.first.data.memo, 'good');
  });
}
