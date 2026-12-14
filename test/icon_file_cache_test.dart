import 'dart:io';
import 'dart:typed_data';

import 'package:chessUnlock/services/icon_file_cache.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  late Directory dir;
  setUp(() async => dir = await Directory.systemTemp.createTemp('icons'));
  tearDown(() async => dir.delete(recursive: true));

  test('writes, reads back and prunes icons', () async {
    final cache = IconFileCache(Directory('${dir.path}/app_icons'));
    await cache.write({
      'com.example.a': Uint8List.fromList([1, 2, 3]),
      'com.example.b': Uint8List.fromList([4, 5]),
    });
    expect(
      await cache.read({'com.example.a', 'com.example.b', 'com.missing'}),
      {
        'com.example.a': [1, 2, 3],
        'com.example.b': [4, 5],
      },
    );
    await cache.retainOnly({'com.example.b'});
    expect(await cache.read({'com.example.a', 'com.example.b'}), {
      'com.example.b': [4, 5],
    });
  });

  test('missing folder reads as empty', () async {
    final cache = IconFileCache(Directory('${dir.path}/none'));
    expect(await cache.read({'x'}), isEmpty);
    await cache.retainOnly({'x'});
  });
}
