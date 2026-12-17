// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ci_helpers/external_data/backend.dart';
import 'package:ci_helpers/external_data/blob_cache.dart';
import 'package:ci_helpers/external_data/fetch.dart';
import 'package:ci_helpers/external_data/lockfile.dart';
import 'package:ci_helpers/external_data/update.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

class _MockBackend extends Mock implements ExternalDataBackend {}

void main() {
  const repo = 'DataDog/ffe-system-test-data';
  const dest = 'fixtures/data';
  final oldCommit = 'a' * 40;
  final newCommit = 'b' * 40;
  String hashOf(String content) => sha256OfBytes(utf8.encode(content));

  late Directory root;
  late BlobCache cache;
  late _MockBackend backend;

  setUp(() async {
    root = Directory.systemTemp.createTempSync('update_');
    cache = BlobCache.inRepository(root);
    backend = _MockBackend();
    await Process.run('git', ['init', '-q'], workingDirectory: root.path);
    File(p.join(root.path, '.gitignore')).writeAsStringSync('$dest/\n');
  });
  tearDown(() => root.deleteSync(recursive: true));

  Lockfile consumerOf(Map<String, String> contents, {String? branch}) =>
      Lockfile(
        repo: repo,
        kind: DatasetKind.consumer,
        commit: oldCommit,
        branch: branch,
        source: 'cases',
        dest: dest,
        files: contents.map((path, content) => MapEntry(path, hashOf(content))),
      );

  /// Serves [contents] under `cases` at [newCommit], for any ref.
  void serve(Map<String, String> contents) {
    when(() => backend.readDirectory(repo, any(), 'cases')).thenAnswer(
      (_) async => (
        commit: newCommit,
        files: contents.map(
          (path, content) =>
              MapEntry(path, Uint8List.fromList(utf8.encode(content))),
        ),
      ),
    );
  }

  File lockfileFile() => lockfileOf(root, 'flags');

  /// Updates [lockfile], once written to the repository.
  Future<UpdateResult> update(Lockfile lockfile, {String? ref}) {
    lockfile.write(lockfileFile()..createSync(recursive: true));
    return updateConsumer(
      'flags',
      lockfile,
      root: root,
      backend: backend,
      cache: cache,
      ref: ref,
    );
  }

  test(
    'moves the commit and files, and fills the dest from the cache',
    () async {
      serve({
        'kept.json': 'kept',
        'changed.json': 'new',
        'added.json': 'added',
      });

      final result = await update(
        consumerOf({
          'kept.json': 'kept',
          'changed.json': 'old',
          'gone.json': 'x',
        }),
      );

      expect(result.isChanged, isTrue);
      expect(result.added, ['added.json']);
      expect(result.changed, ['changed.json']);
      expect(result.removed, ['gone.json']);
      expect(
        result.describe('flags'),
        'flags: aaaaaaa -> bbbbbbb\n'
        '  added.json (added)\n'
        '  changed.json (changed)\n'
        '  gone.json (removed)',
      );
      final written = Lockfile.read(lockfileFile());
      expect(written.commit, newCommit);
      expect(written.files, {
        'added.json': hashOf('added'),
        'changed.json': hashOf('new'),
        'kept.json': hashOf('kept'),
      });
      expect(
        File(p.join(root.path, dest, 'changed.json')).readAsStringSync(),
        'new',
      );
      verifyNever(() => backend.readFiles(any(), any(), any()));
    },
  );

  test('keeps the lockfile when no file changed', () async {
    serve({'a.json': 'a'});

    final lockfile = consumerOf({'a.json': 'a'});

    final result = await update(lockfile);

    expect(result.isChanged, isFalse);
    expect(result.current.commit, oldCommit);
    expect(result.describe('flags'), 'flags: up to date at aaaaaaa');
    expect(lockfileFile().readAsStringSync(), lockfile.encode());
  });

  test('leaves out files the dest ignores, such as .DS_Store', () async {
    serve({'a.json': 'a', '.DS_Store': 'x', 'nested/.DS_Store': 'x'});

    final result = await update(consumerOf({}));

    expect(result.current.files.keys, ['a.json']);
    expect(Lockfile.read(lockfileFile()).files.keys, ['a.json']);
  });

  test('fills the dest when no file changed', () async {
    serve({'a.json': 'a'});

    await update(consumerOf({'a.json': 'a'}));

    expect(File(p.join(root.path, dest, 'a.json')).readAsStringSync(), 'a');
  });

  test('keeps the lockfile when the dest cannot be filled', () async {
    serve({'a.json': 'new'});
    File(p.join(root.path, '.gitignore')).writeAsStringSync('');
    final lockfile = consumerOf({'a.json': 'old'});

    await expectLater(update(lockfile), throwsA(isA<FetchException>()));
    expect(lockfileFile().readAsStringSync(), lockfile.encode());
  });

  for (final (name, branch, ref, expected) in [
    ('the default branch', null, null, 'HEAD'),
    ('the lockfile branch', 'release', null, 'release'),
    ('an explicit ref', 'release', 'v2', 'v2'),
  ]) {
    test('reads $name', () async {
      serve({'a.json': 'a'});

      await update(consumerOf({'a.json': 'a'}, branch: branch), ref: ref);

      verify(() => backend.readDirectory(repo, expected, 'cases')).called(1);
    });
  }

  test('fails when the source is empty upstream', () async {
    serve({});

    final lockfile = consumerOf({'a.json': 'a'});

    await expectLater(
      update(lockfile),
      throwsA(
        isA<UpdateException>().having(
          (e) => e.message,
          'message',
          contains('no file under "cases"'),
        ),
      ),
    );
    expect(lockfileFile().readAsStringSync(), lockfile.encode());
  });

  test('rejects producers', () async {
    final producer = Lockfile(
      repo: 'DataDog/dd-mobile-session-replay-snapshots',
      kind: DatasetKind.producer,
      branch: 'snapshots',
      prefix: 'flutter',
      dest: dest,
      files: const {},
    );

    expect(update(producer), throwsA(isA<UpdateException>()));
  });

  group('publishProducer', () {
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
        (i) async =>
            (i.positionalArguments[2] as Map<String, Uint8List>).length,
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

    File goldensLockfile() => lockfileOf(root, 'goldens');

    Future<UpdateResult> updateFrom(
      Lockfile lockfile, {
      bool removeMissing = false,
    }) {
      lockfile.write(goldensLockfile()..createSync(recursive: true));
      return publishProducer(
        'goldens',
        lockfile,
        root: root,
        backend: backend,
        cache: cache,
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
          File(
            p.join(root.path, dest, 'nested', 'added.png'),
          ).readAsStringSync(),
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
          isA<UpdateException>().having(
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

    test('refuses to drop files missing from the rendered folder', () async {
      render({'a.png': 'a'});
      final lockfile = producerOf({'a.png': 'a', 'b.png': 'b'});

      await expectLater(
        updateFrom(lockfile),
        throwsA(
          isA<UpdateException>().having(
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
          isA<UpdateException>().having(
            (e) => e.message,
            'message',
            contains('has no file'),
          ),
        ),
      );
    });

    test('rejects consumers', () {
      expect(
        updateFrom(consumerOf({'a.json': 'a'})),
        throwsA(isA<UpdateException>()),
      );
    });
  });
}
