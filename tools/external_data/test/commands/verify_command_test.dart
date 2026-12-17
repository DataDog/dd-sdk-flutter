// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:convert';
import 'dart:io';

import 'package:external_data/blob_cache.dart';
import 'package:external_data/lockfile.dart';
import 'package:external_data/commands/dataset_command.dart';
import 'package:external_data/commands/verify_command.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  const dest = 'example/goldens/png';

  Lockfile lockfileWith(Map<String, String> files) => Lockfile(
    repo: 'DataDog/dd-mobile-session-replay-snapshots',
    kind: DatasetKind.producer,
    branch: 'snapshots',
    prefix: 'flutter',
    dest: dest,
    files: files,
  );

  late Directory root;

  setUp(() => root = Directory.systemTemp.createTempSync('verify_'));
  tearDown(() => root.deleteSync(recursive: true));

  Future<VerifyResult> verifyDest(Lockfile lockfile) =>
      VerifyCommand(root, Logger('test')).verifyDest(lockfile);
  Future<String?> destError(Lockfile lockfile) =>
      VerifyCommand(root, Logger('test')).destError(lockfile);

  File destFile(String path) => File(p.join(root.path, dest, path));

  String write(String path, String content) {
    destFile(path)
      ..createSync(recursive: true)
      ..writeAsStringSync(content);
    return BlobCache.sha256OfBytes(utf8.encode(content));
  }

  group('verifyDest', () {
    test('is up to date when every file matches', () async {
      final lockfile = lockfileWith({
        'a.png': write('a.png', 'a'),
        'nested/b.png': write('nested/b.png', 'b'),
      });

      final result = await verifyDest(lockfile);

      expect(result.isUpToDate, isTrue);
    });

    test('is up to date for an empty dataset without a dest', () async {
      expect((await verifyDest(lockfileWith({}))).isUpToDate, isTrue);
    });

    test('reports missing, changed and extra files', () async {
      final lockfile = lockfileWith({
        'kept.png': write('kept.png', 'kept'),
        'changed.png': write('changed.png', 'old'),
        'missing.png': BlobCache.sha256OfBytes(utf8.encode('missing')),
      });
      write('changed.png', 'new');
      write('nested/extra.png', 'extra');

      final result = await verifyDest(lockfile);

      expect(result.isUpToDate, isFalse);
      expect(result.missing, ['missing.png']);
      expect(result.mismatched, ['changed.png']);
      expect(result.extra, ['nested/extra.png']);
      expect(
        result.describe('sr_goldens'),
        'sr_goldens is out of date:\n'
        '  missing.png (missing)\n'
        '  changed.png (changed)\n'
        '  nested/extra.png (not in the lockfile)\n'
        'Run `melos external_data:fetch` to update it.',
      );
    });

    test('ignores .DS_Store and empty folders', () async {
      final lockfile = lockfileWith({'a.png': write('a.png', 'a')});
      write('.DS_Store', '');
      write('nested/.DS_Store', '');
      Directory(p.join(root.path, dest, 'empty')).createSync();

      expect((await verifyDest(lockfile)).isUpToDate, isTrue);
    });

    test('rejects a link in place of a file', () async {
      final hash = write('a.png', 'a');
      final real = File(p.join(root.path, 'real.png'))..writeAsStringSync('a');
      destFile('a.png').deleteSync();
      Link(destFile('a.png').path).createSync(real.path);

      final result = await verifyDest(lockfileWith({'a.png': hash}));

      expect(result.missing, ['a.png']);
      expect(result.extra, ['a.png']);
    }, testOn: '!windows');
  });

  group('destError', () {
    Future<void> git(List<String> arguments) async {
      final result = await Process.run(
        'git',
        arguments,
        workingDirectory: root.path,
      );
      if (result.exitCode != 0) fail('git $arguments: ${result.stderr}');
    }

    void ignore(String rule) =>
        File(p.join(root.path, '.gitignore')).writeAsStringSync('$rule\n');

    setUp(() => git(['init', '-q']));

    test('accepts an ignored dest that does not exist yet', () async {
      ignore('png/');

      expect(await destError(lockfileWith({})), isNull);
    });

    test('accepts an ignored dest that exists', () async {
      ignore('png/');
      write('a.png', 'a');

      expect(await destError(lockfileWith({})), isNull);
    });

    test('rejects a dest that is not ignored', () async {
      expect(
        await destError(lockfileWith({})),
        contains('must be git-ignored'),
      );
    });

    test('rejects an ignored dest holding tracked files', () async {
      write('a.png', 'a');
      await git(['add', '$dest/a.png']);
      ignore('png/');

      expect(
        await destError(lockfileWith({})),
        contains('holds tracked files'),
      );
    });

    for (final overlapping in [
      '.build',
      '.build/external-data',
      '.build/external-data/blobs/data',
      '.build/External-Data',
    ]) {
      test('rejects $overlapping, which overlaps the cache', () async {
        ignore('.build/');
        final lockfile = Lockfile(
          repo: 'DataDog/dd-mobile-session-replay-snapshots',
          kind: DatasetKind.producer,
          branch: 'snapshots',
          prefix: 'flutter',
          dest: overlapping,
          files: const {},
        );

        expect(
          await destError(lockfile),
          contains('overlaps .build/external-data'),
        );
      });
    }

    test('reports git failures outside a repository', () async {
      Directory(p.join(root.path, '.git')).deleteSync(recursive: true);

      expect(
        await destError(lockfileWith({})),
        contains('isn\'t a git repository'),
      );
    });
  });
}
