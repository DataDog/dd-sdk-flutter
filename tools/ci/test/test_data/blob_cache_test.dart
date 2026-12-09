// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:convert';
import 'dart:io';

import 'package:ci_helpers/test_data/blob_cache.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  late Directory root;
  late BlobCache cache;
  final content = utf8.encode('golden');
  final hash = sha256OfBytes(content);

  setUp(() {
    root = Directory.systemTemp.createTempSync('blob_cache_');
    cache = BlobCache.inRepository(root);
  });
  tearDown(() => root.deleteSync(recursive: true));

  test('hashes files and bytes alike', () async {
    final file = File(p.join(root.path, 'f'))..writeAsBytesSync(content);

    // printf golden | shasum -a 256
    const expected =
        'dd56de4137951d9c92681b03416ec15f886b4482a27e3a517d32f085244cbe5d';
    expect(hash, expected);
    expect(await sha256OfFile(file), expected);
  });

  test('lives in .build/test-data/blobs', () {
    expect(
      cache.directory.path,
      p.join(root.path, '.build', 'test-data', 'blobs'),
    );
  });

  test('stores and copies a blob', () async {
    expect(cache.contains(hash), isFalse);

    await cache.put(hash, content);
    final target = File(p.join(root.path, 'dest', 'nested', 'golden.png'));
    await cache.copyTo(hash, target);

    expect(cache.contains(hash), isTrue);
    expect(target.readAsBytesSync(), content);
    expect(FileSystemEntity.isLinkSync(target.path), isFalse);
  });

  test('rejects content that does not match its hash', () async {
    final wrong = 'f' * 64;

    await expectLater(
      cache.put(wrong, content),
      throwsA(
        isA<BlobHashMismatch>()
            .having((e) => e.expected, 'expected', wrong)
            .having((e) => e.actual, 'actual', hash),
      ),
    );
    expect(cache.contains(wrong), isFalse);
  });

  test('leaves no temporary file behind', () async {
    await cache.put(hash, content);
    await cache.put(hash, content);

    expect(cache.directory.listSync().map((e) => p.basename(e.path)), [hash]);
  });

  test('overwrites an existing target', () async {
    await cache.put(hash, content);
    final target = File(p.join(root.path, 'golden.png'))
      ..writeAsStringSync('stale');

    await cache.copyTo(hash, target);

    expect(target.readAsBytesSync(), content);
  });

  test('fails to copy a blob it does not have', () {
    expect(cache.copyTo(hash, File(p.join(root.path, 'x'))), throwsStateError);
  });
}
