// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:external_data/backend.dart';
import 'package:external_data/blob_cache.dart';
import 'package:external_data/cli.dart';
import 'package:external_data/lockfile.dart';
import 'package:logging/logging.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

class _MockBackend extends Mock implements ExternalDataBackend {}

void main() {
  late Directory root;
  late _MockBackend backend;
  final logger = Logger('external_data_test');
  late List<LogRecord> records;
  late StreamSubscription<LogRecord> subscription;

  /// What the tool printed to stdout, one record per line.
  String out() => [
    for (final record in records)
      if (record.level < Level.WARNING) '${record.message}\n',
  ].join();

  /// What the tool printed to stderr, one record per line.
  String err() => [
    for (final record in records)
      if (record.level >= Level.WARNING) '${record.message}\n',
  ].join();

  setUpAll(() {
    registerFallbackValue(<String>{});
    hierarchicalLoggingEnabled = true;
  });

  setUp(() async {
    root = Directory.systemTemp.createTempSync('external_data_cli_');
    backend = _MockBackend();
    records = [];
    subscription = logger.onRecord.listen(records.add);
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
  tearDown(() async {
    await subscription.cancel();
    logger.level = null;
    root.deleteSync(recursive: true);
  });

  void writeLockfile(String name, String file) {
    Lockfile(
      repo: 'DataDog/ffe-system-test-data',
      kind: DatasetKind.consumer,
      commit: 'c' * 40,
      source: name,
      dest: 'data/$name',
      files: {file: BlobCache.sha256OfBytes(utf8.encode(file))},
    ).write(
      File(p.join(root.path, lockfilesDirectory, '$name$lockfileExtension'))
        ..createSync(recursive: true),
    );
  }

  void writeProducer() => Lockfile(
    repo: 'DataDog/dd-mobile-session-replay-snapshots',
    kind: DatasetKind.producer,
    branch: 'snapshots',
    prefix: 'flutter',
    dest: 'data/goldens',
    files: const {},
  ).write(Lockfile.fileOf(root, 'goldens')..createSync(recursive: true));

  Future<int> run(List<String> arguments) => runExternalData(
    arguments,
    root: root,
    logger: logger,
    reader: backend,
    publisher: backend,
  );

  test('fetches every dataset, then verifies them', () async {
    writeLockfile('flags', 'a.json');
    writeLockfile('goldens', 'b.png');

    expect(await run(['fetch']), 0);
    expect(out(), contains('flags: copied 1 file(s)'));
    expect(out(), contains('goldens: copied 1 file(s)'));

    records.clear();
    expect(await run(['verify']), 0);
    expect(out(), 'flags: up to date\ngoldens: up to date\n');
  });

  test('--verbose logs at the fine level', () async {
    expect(await run(['--verbose', 'verify']), 0);

    expect(logger.level, Level.FINE);
    expect(Logger.root.level, isNot(Level.FINE));
  });

  test('fetches only the named datasets', () async {
    writeLockfile('flags', 'a.json');
    writeLockfile('goldens', 'b.png');

    expect(await run(['fetch', 'goldens']), 0);

    expect(out(), startsWith('goldens:'));
    expect(out(), isNot(contains('flags')));
  });

  test('verify fails on a stale dataset, offline', () async {
    writeLockfile('flags', 'a.json');

    expect(await run(['verify']), 1);

    expect(err(), contains('a.json (missing)'));
    verifyNever(() => backend.readFiles(any(), any(), any()));
  });

  test('verify fails on a dest that is not git-ignored', () async {
    writeLockfile('flags', 'a.json');
    File(p.join(root.path, '.gitignore')).deleteSync();

    expect(await run(['verify']), 1);

    expect(err(), contains('must be git-ignored'));
  });

  test('rejects an unknown dataset as a usage error', () async {
    writeLockfile('flags', 'a.json');

    expect(await run(['fetch', 'nope']), 64);

    expect(err(), contains('Unknown dataset(s): nope. Known: flags.'));
  });

  test('reports a failed fetch', () async {
    writeLockfile('flags', 'a.json');
    when(
      () => backend.readFiles(any(), any(), any()),
    ).thenThrow(BackendException('network down'));

    expect(await run(['fetch']), 1);

    expect(err(), contains('network down'));
  });

  test('reports an invalid lockfile', () async {
    File(p.join(root.path, lockfilesDirectory, 'bad$lockfileExtension'))
      ..createSync(recursive: true)
      ..writeAsStringSync('{}');

    expect(await run(['verify']), 1);

    expect(err(), contains('bad.lock.json'));
  });

  test('does nothing without lockfiles', () async {
    expect(await run(['fetch']), 0);
    expect(await run(['verify']), 0);

    expect(out(), isEmpty);
  });

  group('update', () {
    final newCommit = 'd' * 40;

    void serveDirectory(Map<String, String> contents) {
      when(() => backend.readDirectory(any(), any(), any())).thenAnswer(
        (_) async => (
          commit: newCommit,
          files: contents.map(
            (path, content) =>
                MapEntry(path, Uint8List.fromList(utf8.encode(content))),
          ),
        ),
      );
    }

    test('updates every consumer and reports a change', () async {
      writeLockfile('flags', 'a.json');
      writeProducer();
      serveDirectory({'a.json': 'a.json', 'b.json': 'b.json'});

      expect(await run(['update']), 0);

      expect(out(), contains('flags: ccccccc -> ddddddd'));
      expect(out(), endsWith('changed=true\n'));
      expect(Lockfile.read(Lockfile.fileOf(root, 'flags')).commit, newCommit);
      verify(() => backend.readDirectory(any(), any(), any())).called(1);
    });

    test('reports no change when upstream files are the same', () async {
      writeLockfile('flags', 'a.json');
      serveDirectory({'a.json': 'a.json'});

      expect(await run(['update']), 0);

      expect(out(), endsWith('changed=false\n'));
    });

    test('passes --ref', () async {
      writeLockfile('flags', 'a.json');
      serveDirectory({'a.json': 'a.json'});

      expect(await run(['update', '--ref', 'v2']), 0);

      verify(() => backend.readDirectory(any(), 'v2', 'flags')).called(1);
    });

    // The Windows CI image's git (2.26) predates `git fetch --stdin`.
    test('reads a local checkout with --source', () async {
      writeLockfile('flags', 'a.json');
      final checkout = Directory(p.join(root.path, 'checkout'))..createSync();
      File(p.join(checkout.path, 'flags', 'a.json'))
        ..createSync(recursive: true)
        ..writeAsStringSync('unpushed');
      Future<String> git(List<String> arguments) async =>
          '${(await Process.run('git', ['-c', 'user.email=t@t', '-c', 'user.name=t', ...arguments], workingDirectory: checkout.path)).stdout}'
              .trim();
      await git(['init', '-q']);
      await git(['add', '-A']);
      await git(['commit', '-q', '-m', 'unpushed']);
      final head = await git(['rev-parse', 'HEAD']);

      expect(await run(['update', 'flags', '--source', checkout.path]), 0);

      final lockfile = Lockfile.read(Lockfile.fileOf(root, 'flags'));
      expect(lockfile.commit, head);
      expect(lockfile.files, {
        'a.json': BlobCache.sha256OfBytes(utf8.encode('unpushed')),
      });
      expect(err(), contains('Warning: $head comes from'));
      verifyNever(() => backend.readDirectory(any(), any(), any()));
    }, testOn: '!windows');

    test('--source takes exactly one dataset', () async {
      writeLockfile('flags', 'a.json');
      writeLockfile('other', 'b.json');

      expect(await run(['update', '--source', root.path]), 64);

      expect(err(), contains('--source takes exactly one dataset name'));
    });

    test('rejects a named producer as a usage error', () async {
      writeProducer();

      expect(await run(['update', 'goldens']), 64);

      expect(err(), contains('goldens: producers are updated with `publish`'));
    });
  });

  group('publish', () {
    setUpAll(() => registerFallbackValue(<String, Uint8List>{}));

    late Directory rendered;

    setUp(() {
      rendered = Directory(p.join(root.path, 'rendered'))..createSync();
      File(p.join(rendered.path, 'a.png')).writeAsStringSync('a');
      when(
        () => backend.writeFiles(
          any(),
          any(),
          any(),
          message: any(named: 'message'),
        ),
      ).thenAnswer((_) async => 1);
    });

    test('uploads a producer and reports a change', () async {
      writeProducer();

      expect(await run(['publish', 'goldens', '--from', rendered.path]), 0);

      expect(out(), contains('goldens: uploaded 1 new file(s)'));
      expect(out(), endsWith('changed=true\n'));
      expect(Lockfile.read(Lockfile.fileOf(root, 'goldens')).files.keys, [
        'a.png',
      ]);
    });

    for (final (name, arguments, message) in [
      (
        'exactly one dataset name',
        ['publish', '--from', 'x'],
        'publish takes exactly one dataset name',
      ),
      ('--from', ['publish', 'goldens'], 'publish needs --from <dir>'),
    ]) {
      test('needs $name', () async {
        writeProducer();

        expect(await run(arguments), 64);

        expect(err(), contains(message));
      });
    }

    test('rejects a consumer as a usage error', () async {
      writeLockfile('flags', 'a.json');

      expect(await run(['publish', 'flags', '--from', rendered.path]), 64);

      expect(
        err(),
        contains('flags is a consumer: it is updated with `update`'),
      );
    });
  });
}
