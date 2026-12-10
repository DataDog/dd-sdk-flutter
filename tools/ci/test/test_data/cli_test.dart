// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ci_helpers/test_data/backend.dart';
import 'package:ci_helpers/test_data/blob_cache.dart';
import 'package:ci_helpers/test_data/cli.dart';
import 'package:ci_helpers/test_data/lockfile.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

class _MockBackend extends Mock implements TestDataBackend {}

void main() {
  late Directory root;
  late _MockBackend backend;
  late StringBuffer out;
  late StringBuffer err;

  setUpAll(() => registerFallbackValue(<String>{}));

  setUp(() async {
    root = Directory.systemTemp.createTempSync('test_data_cli_');
    backend = _MockBackend();
    out = StringBuffer();
    err = StringBuffer();
    await Process.run('git', ['init', '-q'], workingDirectory: root.path);
    File(p.join(root.path, '.gitignore')).writeAsStringSync('data/\n');
    when(() => backend.readFiles(any(), any(), any())).thenAnswer((i) async {
      final paths = i.positionalArguments[2] as Set<String>;
      return {
        for (final path in paths)
          path: Uint8List.fromList(utf8.encode(p.posix.basename(path))),
      };
    });
  });
  tearDown(() => root.deleteSync(recursive: true));

  void writeLockfile(String name, String file) {
    Lockfile(
      repo: 'DataDog/ffe-system-test-data',
      kind: DatasetKind.consumer,
      commit: 'c' * 40,
      source: name,
      dest: 'data/$name',
      files: {file: sha256OfBytes(utf8.encode(file))},
    ).write(
      File(p.join(root.path, lockfilesDirectory, '$name$lockfileExtension'))
        ..createSync(recursive: true),
    );
  }

  Future<int> run(List<String> arguments) => runTestData(
    arguments,
    root: root,
    backend: () => backend,
    out: out,
    err: err,
  );

  test('fetches every dataset, then verifies them', () async {
    writeLockfile('flags', 'a.json');
    writeLockfile('goldens', 'b.png');

    expect(await run(['fetch']), 0);
    expect(out.toString(), contains('flags: copied 1 file(s)'));
    expect(out.toString(), contains('goldens: copied 1 file(s)'));

    out.clear();
    expect(await run(['verify']), 0);
    expect(out.toString(), 'flags: up to date\ngoldens: up to date\n');
  });

  test('fetches only the named datasets', () async {
    writeLockfile('flags', 'a.json');
    writeLockfile('goldens', 'b.png');

    expect(await run(['fetch', 'goldens']), 0);

    expect(out.toString(), startsWith('goldens:'));
    expect(out.toString(), isNot(contains('flags')));
  });

  test('verify fails on a stale dataset, offline', () async {
    writeLockfile('flags', 'a.json');

    expect(await run(['verify']), 1);

    expect(out.toString(), contains('a.json (missing)'));
    verifyNever(() => backend.readFiles(any(), any(), any()));
  });

  test('verify fails on a dest that is not git-ignored', () async {
    writeLockfile('flags', 'a.json');
    File(p.join(root.path, '.gitignore')).deleteSync();

    expect(await run(['verify']), 1);

    expect(out.toString(), contains('must be git-ignored'));
  });

  test('rejects an unknown dataset as a usage error', () async {
    writeLockfile('flags', 'a.json');

    expect(await run(['fetch', 'nope']), 64);

    expect(err.toString(), contains('Unknown dataset(s): nope. Known: flags.'));
  });

  test('reports a failed fetch', () async {
    writeLockfile('flags', 'a.json');
    when(
      () => backend.readFiles(any(), any(), any()),
    ).thenThrow(BackendException('network down'));

    expect(await run(['fetch']), 1);

    expect(err.toString(), contains('network down'));
  });

  test('reports an invalid lockfile', () async {
    File(p.join(root.path, lockfilesDirectory, 'bad$lockfileExtension'))
      ..createSync(recursive: true)
      ..writeAsStringSync('{}');

    expect(await run(['verify']), 1);

    expect(err.toString(), contains('bad.lock.json'));
  });

  test('does nothing without lockfiles', () async {
    expect(await run(['fetch']), 0);
    expect(await run(['verify']), 0);

    expect(out.toString(), isEmpty);
  });
}
