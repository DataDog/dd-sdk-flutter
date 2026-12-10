// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ci_helpers/test_data/backend.dart';
import 'package:ci_helpers/test_data/blob_cache.dart';
import 'package:ci_helpers/test_data/lockfile.dart';
import 'package:ci_helpers/test_data/update.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

class _MockBackend extends Mock implements TestDataBackend {}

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
}
