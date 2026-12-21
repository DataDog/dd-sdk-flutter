// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:external_data/backend.dart';
import 'package:external_data/blob_cache.dart';
import 'package:external_data/lockfile.dart';
import 'package:external_data/commands/dataset_command.dart';
import 'package:external_data/commands/publish_command.dart';
import 'package:mocktail/mocktail.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

class _MockBackend extends Mock implements ExternalDataBackend {}

void main() {
  const dest = 'fixtures/data';
  String hashOf(String content) =>
      BlobCache.sha256OfBytes(utf8.encode(content));

  late Directory root;
  late _MockBackend backend;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('publish_');
    backend = _MockBackend();
    await Process.run('git', ['init', '-q'], workingDirectory: root.path);
    File(p.join(root.path, '.gitignore')).writeAsStringSync('$dest/\n');
  });
  tearDown(() => root.deleteSync(recursive: true));

  const store = 'DataDog/dd-mobile-session-replay-snapshots';
  late Directory rendered;

  setUpAll(() => registerFallbackValue(<String, Uint8List>{}));

  setUp(() {
    rendered = Directory(p.join(root.path, 'rendered'))..createSync();
    when(
      () => backend.writeFiles(
        any(),
        any(),
        any(),
        message: any(named: 'message'),
      ),
    ).thenAnswer(
      (i) async => (i.positionalArguments[2] as Map<String, Uint8List>).length,
    );
  });

  Lockfile producerOf(Map<String, String> contents) => Lockfile(
    repo: store,
    kind: DatasetKind.producer,
    branch: 'snapshots',
    prefix: 'flutter',
    dest: dest,
    files: contents.map((path, content) => MapEntry(path, hashOf(content))),
  );

  void render(Map<String, String> contents) {
    for (final MapEntry(key: path, value: content) in contents.entries) {
      File(p.join(rendered.path, path))
        ..createSync(recursive: true)
        ..writeAsStringSync(content);
    }
  }

  String storePath(String content) {
    final hash = hashOf(content);
    return 'flutter/${hash[0]}/$hash.png';
  }

  File goldensLockfile() => Lockfile.fileOf(root, 'goldens');

  Future<LockfileChange> updateFrom(
    Lockfile lockfile, {
    bool removeMissing = false,
  }) {
    lockfile.write(goldensLockfile()..createSync(recursive: true));
    return PublishCommand(root, backend, Logger('test')).publishProducer(
      'goldens',
      lockfile,
      from: rendered,
      removeMissing: removeMissing,
    );
  }

  test(
    'uploads the new and changed files, then rewrites the lockfile',
    () async {
      render({
        'kept.png': 'kept',
        'changed.png': 'new',
        'nested/added.png': 'added',
      });
      File(p.join(rendered.path, '.DS_Store')).writeAsStringSync('');

      final result = await updateFrom(
        producerOf({'kept.png': 'kept', 'changed.png': 'old'}),
      );

      expect(result.added, ['nested/added.png']);
      expect(result.changed, ['changed.png']);
      expect(result.removed, isEmpty);
      expect(result.uploaded, 2);
      expect(
        result.describe('goldens'),
        'goldens: uploaded 2 new file(s) to $store\n'
        '  nested/added.png (added)\n'
        '  changed.png (changed)',
      );
      final uploaded =
          verify(
                () => backend.writeFiles(
                  store,
                  'snapshots',
                  captureAny(),
                  message: 'Add files of goldens',
                ),
              ).captured.single
              as Map<String, Uint8List>;
      expect(
        uploaded.keys,
        unorderedEquals([storePath('new'), storePath('added')]),
      );
      expect(Lockfile.read(goldensLockfile()).files, {
        'changed.png': hashOf('new'),
        'kept.png': hashOf('kept'),
        'nested/added.png': hashOf('added'),
      });
      expect(
        File(p.join(root.path, dest, 'nested', 'added.png')).readAsStringSync(),
        'added',
      );
    },
  );

  test('changes nothing when the rendered files match', () async {
    render({'a.png': 'a'});
    final lockfile = producerOf({'a.png': 'a'});

    final result = await updateFrom(lockfile);

    expect(result.isChanged, isFalse);
    expect(result.describe('goldens'), 'goldens: up to date');
    expect(goldensLockfile().readAsStringSync(), lockfile.encode());
    verifyNever(
      () => backend.writeFiles(
        any(),
        any(),
        any(),
        message: any(named: 'message'),
      ),
    );
  });

  test('fills the dest when the rendered files match', () async {
    render({'a.png': 'a'});

    await updateFrom(producerOf({'a.png': 'a'}));

    expect(File(p.join(root.path, dest, 'a.png')).readAsStringSync(), 'a');
  });

  test('checks the dest before uploading', () async {
    render({'a.png': 'new'});
    File(p.join(root.path, '.gitignore')).writeAsStringSync('');
    final lockfile = producerOf({'a.png': 'old'});

    await expectLater(
      updateFrom(lockfile),
      throwsA(
        isA<DatasetException>().having(
          (e) => e.message,
          'message',
          contains('must be git-ignored'),
        ),
      ),
    );
    expect(goldensLockfile().readAsStringSync(), lockfile.encode());
    verifyNever(
      () => backend.writeFiles(
        any(),
        any(),
        any(),
        message: any(named: 'message'),
      ),
    );
  });

  test('checks the new lockfile before uploading', () async {
    render({'a.png': 'a'});
    File(p.join(rendered.path, 'A.png')).writeAsStringSync('b');
    if (Directory(rendered.path).listSync().length < 2) {
      markTestSkipped('needs a case-sensitive disk to render a.png and A.png');
      return;
    }
    final lockfile = producerOf({'a.png': 'old'});

    await expectLater(
      updateFrom(lockfile),
      throwsA(
        isA<DatasetException>().having(
          (e) => e.message,
          'message',
          contains('same path'),
        ),
      ),
    );
    expect(goldensLockfile().readAsStringSync(), lockfile.encode());
    verifyNever(
      () => backend.writeFiles(
        any(),
        any(),
        any(),
        message: any(named: 'message'),
      ),
    );
  });

  test('refuses to drop files missing from the rendered folder', () async {
    render({'a.png': 'a'});
    final lockfile = producerOf({'a.png': 'a', 'b.png': 'b'});

    await expectLater(
      updateFrom(lockfile),
      throwsA(
        isA<DatasetException>().having(
          (e) => e.message,
          'message',
          allOf(
            contains('missing 1 file(s)'),
            contains('b.png'),
            contains('--remove-missing'),
          ),
        ),
      ),
    );
    expect(goldensLockfile().readAsStringSync(), lockfile.encode());
    verifyNever(
      () => backend.writeFiles(
        any(),
        any(),
        any(),
        message: any(named: 'message'),
      ),
    );
  });

  test('removes missing files with removeMissing', () async {
    render({'a.png': 'a'});

    final result = await updateFrom(
      producerOf({'a.png': 'a', 'b.png': 'b'}),
      removeMissing: true,
    );

    expect(result.removed, ['b.png']);
    expect(Lockfile.read(goldensLockfile()).files.keys, ['a.png']);
  });

  test('does not write the lockfile when the upload fails', () async {
    render({'a.png': 'new'});
    final lockfile = producerOf({'a.png': 'old'});
    when(
      () => backend.writeFiles(
        any(),
        any(),
        any(),
        message: any(named: 'message'),
      ),
    ).thenThrow(BackendException('push rejected'));

    await expectLater(updateFrom(lockfile), throwsA(isA<BackendException>()));
    expect(goldensLockfile().readAsStringSync(), lockfile.encode());
  });

  test('fails on an empty folder', () {
    expect(
      updateFrom(producerOf({})),
      throwsA(
        isA<DatasetException>().having(
          (e) => e.message,
          'message',
          contains('has no file'),
        ),
      ),
    );
  });
}
