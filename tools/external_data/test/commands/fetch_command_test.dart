// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:external_data/backend.dart';
import 'package:external_data/blob_cache.dart';
import 'package:external_data/commands/dataset_command.dart';
import 'package:external_data/commands/fetch_command.dart';
import 'package:external_data/lockfile.dart';
import 'package:mocktail/mocktail.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

class _MockBackend extends Mock implements ExternalDataBackend {}

void main() {
  const dest = 'fixtures/data';
  final commit = 'c' * 40;
  String hashOf(String content) =>
      BlobCache.sha256OfBytes(utf8.encode(content));

  late Directory root;
  late BlobCache cache;
  late _MockBackend backend;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('fetch_');
    cache = BlobCache.inRepository(root);
    backend = _MockBackend();
    await Process.run('git', ['init', '-q'], workingDirectory: root.path);
    File(p.join(root.path, '.gitignore')).writeAsStringSync('$dest/\n');
  });
  tearDown(() => root.deleteSync(recursive: true));

  Lockfile consumerOf(Map<String, String> contents) => Lockfile(
    repo: 'DataDog/ffe-system-test-data',
    kind: DatasetKind.consumer,
    commit: commit,
    source: 'cases',
    dest: dest,
    files: contents.map((path, content) => MapEntry(path, hashOf(content))),
  );

  Lockfile producerOf(Map<String, String> contents) => Lockfile(
    repo: 'DataDog/dd-mobile-session-replay-snapshots',
    kind: DatasetKind.producer,
    branch: 'snapshots',
    prefix: 'flutter',
    dest: dest,
    files: contents.map((path, content) => MapEntry(path, hashOf(content))),
  );

  /// Serves [contents], by remote path, for any request.
  void serve(Map<String, String> contents) {
    when(() => backend.readFiles(any(), any(), any())).thenAnswer((i) async {
      final paths = i.positionalArguments[2] as Set<String>;
      return {
        for (final MapEntry(key: path, value: content) in contents.entries)
          if (paths.contains(path))
            path: Uint8List.fromList(utf8.encode(content)),
      };
    });
  }

  File destFile(String path) => File(p.join(root.path, dest, path));

  Map<String, String> destContents() {
    final directory = Directory(p.join(root.path, dest));
    if (!directory.existsSync()) return {};
    return {
      for (final file in directory.listSync(recursive: true).whereType<File>())
        p.posix.joinAll(p.split(p.relative(file.path, from: directory.path))):
            file.readAsStringSync(),
    };
  }

  Future<FetchResult> fetch(Lockfile lockfile) => FetchCommand(
    root,
    backend,
    Logger('test'),
  ).fetchDataset('dataset', lockfile, backend);

  setUpAll(() => registerFallbackValue(<String>{}));

  test('downloads a consumer at its commit, under its source', () async {
    final lockfile = consumerOf({'a.json': 'a', 'nested/b.json': 'b'});
    serve({'cases/a.json': 'a', 'cases/nested/b.json': 'b'});

    final result = await fetch(lockfile);

    expect(destContents(), {'a.json': 'a', 'nested/b.json': 'b'});
    expect(result.downloaded, 2);
    expect(result.copied, 2);
    verify(
      () => backend.readFiles('DataDog/ffe-system-test-data', commit, {
        'cases/a.json',
        'cases/nested/b.json',
      }),
    ).called(1);
  });

  test('downloads a producer at its branch, once per hash', () async {
    final lockfile = producerOf({'a.png': 'same', 'b.png': 'same'});
    final hash = hashOf('same');
    serve({'flutter/${hash[0]}/$hash.png': 'same'});

    await fetch(lockfile);

    expect(destContents(), {'a.png': 'same', 'b.png': 'same'});
    verify(
      () => backend.readFiles(
        'DataDog/dd-mobile-session-replay-snapshots',
        'snapshots',
        {'flutter/${hash[0]}/$hash.png'},
      ),
    ).called(1);
  });

  test('reads nothing when the dest is up to date', () async {
    final lockfile = consumerOf({'a.json': 'a'});
    serve({'cases/a.json': 'a'});
    await fetch(lockfile);
    clearInteractions(backend);

    final result = await fetch(lockfile);

    expect(result.changed, isFalse);
    expect(result.describe('dataset'), 'dataset: up to date');
    verifyNever(() => backend.readFiles(any(), any(), any()));
  });

  test('copies cached files without reading the network', () async {
    final lockfile = consumerOf({'a.json': 'a'});
    serve({'cases/a.json': 'a'});
    await fetch(lockfile);
    Directory(p.join(root.path, dest)).deleteSync(recursive: true);
    clearInteractions(backend);

    final result = await fetch(lockfile);

    expect(destContents(), {'a.json': 'a'});
    expect(result.downloaded, 0);
    expect(result.copied, 1);
    verifyNever(() => backend.readFiles(any(), any(), any()));
  });

  test('fails when a cached blob changed on disk', () async {
    final lockfile = consumerOf({'a.json': 'a'});
    serve({'cases/a.json': 'a'});
    await fetch(lockfile);
    Directory(p.join(root.path, dest)).deleteSync(recursive: true);
    File(
      p.join(cache.directory.path, hashOf('a')),
    ).writeAsStringSync('corrupted');

    await expectLater(
      fetch(lockfile),
      throwsA(
        isA<DatasetException>().having(
          (e) => e.message,
          'message',
          contains('cached copy of a.json is corrupted'),
        ),
      ),
    );
  });

  test('restores changed files and removes extra ones', () async {
    final lockfile = consumerOf({'a.json': 'a', 'b.json': 'b'});
    serve({'cases/a.json': 'a', 'cases/b.json': 'b'});
    await fetch(lockfile);
    destFile('a.json').writeAsStringSync('edited');
    destFile('nested/extra.json')
      ..createSync(recursive: true)
      ..writeAsStringSync('extra');
    destFile('.DS_Store').writeAsStringSync('');

    final result = await fetch(lockfile);

    expect(destContents(), {'a.json': 'a', 'b.json': 'b', '.DS_Store': ''});
    expect(result.copied, 1);
    expect(result.removed, 1);
    expect(
      result.describe('dataset'),
      'dataset: copied 1 file(s) (0 downloaded), removed 1',
    );
  });

  test('removes the folders that extra files leave empty', () async {
    serve({'cases/old/a.json': 'a', 'cases/b.json': 'b'});
    await fetch(consumerOf({'old/a.json': 'a', 'b.json': 'b'}));

    await fetch(consumerOf({'b.json': 'b'}));

    expect(Directory(p.join(root.path, dest, 'old')).existsSync(), isFalse);
    expect(Directory(p.join(root.path, dest)).existsSync(), isTrue);
  });

  for (final ignored in [false, true]) {
    test('renames a folder that only changed case'
        '${ignored ? ', holding a .DS_Store' : ''}', () async {
      serve({'cases/cases/a.json': 'a', 'cases/Cases/a.json': 'a'});
      await fetch(consumerOf({'cases/a.json': 'a'}));
      if (ignored) destFile('cases/.DS_Store').writeAsStringSync('');

      await fetch(consumerOf({'Cases/a.json': 'a'}));

      expect(destContents(), {'Cases/a.json': 'a'});
    });
  }

  test('replaces a folder in place of a file', () async {
    serve({'cases/a/b.json': 'b', 'cases/a': 'a'});
    await fetch(consumerOf({'a/b.json': 'b'}));
    destFile('a/.DS_Store').writeAsStringSync('');

    await fetch(consumerOf({'a': 'a'}));

    expect(destContents(), {'a': 'a'});
  });

  test('replaces a link in place of a file, leaving its target', () async {
    final lockfile = consumerOf({'a.json': 'a'});
    serve({'cases/a.json': 'a'});
    final target = File(p.join(root.path, 'target.json'))
      ..writeAsStringSync('target');
    Link(destFile('a.json').path).createSync(target.path, recursive: true);

    await fetch(lockfile);

    expect(FileSystemEntity.isLinkSync(destFile('a.json').path), isFalse);
    expect(destFile('a.json').readAsStringSync(), 'a');
    expect(target.readAsStringSync(), 'target');
  }, testOn: '!windows');

  test('fails when a consumer file is not upstream', () async {
    serve({});

    await expectLater(
      fetch(consumerOf({'a.json': 'a'})),
      throwsA(
        isA<DatasetException>().having(
          (e) => e.message,
          'message',
          allOf(
            contains('cases/a.json isn\'t in DataDog/ffe-system-test-data'),
            contains('melos external_data:update -- dataset'),
          ),
        ),
      ),
    );
    expect(destContents(), isEmpty);
  });

  test('fails when a producer file was never uploaded', () async {
    serve({});

    await expectLater(
      fetch(producerOf({'a.png': 'a'})),
      throwsA(
        isA<DatasetException>().having(
          (e) => e.message,
          'message',
          contains('a.png (${hashOf('a')}) was never uploaded'),
        ),
      ),
    );
  });

  test('fails when the remote content does not match the lockfile', () async {
    serve({'cases/a.json': 'tampered'});

    await expectLater(
      fetch(consumerOf({'a.json': 'a'})),
      throwsA(
        isA<DatasetException>().having(
          (e) => e.message,
          'message',
          contains('doesn\'t match the lockfile'),
        ),
      ),
    );
    expect(cache.contains(hashOf('a')), isFalse);
    expect(destContents(), isEmpty);
  });

  test('refuses a dest that is not git-ignored, offline', () async {
    File(p.join(root.path, '.gitignore')).deleteSync();

    await expectLater(
      fetch(consumerOf({'a.json': 'a'})),
      throwsA(
        isA<DatasetException>().having(
          (e) => e.message,
          'message',
          contains('must be git-ignored'),
        ),
      ),
    );
    verifyNever(() => backend.readFiles(any(), any(), any()));
  });
}
