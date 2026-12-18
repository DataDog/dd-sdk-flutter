// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:convert';
import 'dart:io';

import 'package:external_data/lockfile.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

void main() {
  final commit = 'a' * 40;
  final hashA = 'a' * 64;
  final hashB = 'b' * 64;
  final consumer = <String, dynamic>{
    'repo': 'DataDog/ffe-system-test-data',
    'kind': 'consumer',
    'commit': commit,
    'source': 'precomputed-assignments',
    'dest': 'packages/datadog_flags/test/fixtures/precomputed',
    'files': {'cases/all-types.json': hashA},
  };
  final producer = <String, dynamic>{
    'repo': 'DataDog/dd-mobile-session-replay-snapshots',
    'kind': 'producer',
    'branch': 'snapshots',
    'prefix': 'flutter',
    'dest': 'packages/datadog_session_replay/example/golden_test/goldens/png',
    'files': {'checkboxes.png': hashA},
  };

  Lockfile parse(Map<String, dynamic> json) => Lockfile.parse(jsonEncode(json));

  Matcher throwsInvalid(String message) => throwsA(
    isA<LockfileException>().having(
      (e) => e.message,
      'message',
      contains(message),
    ),
  );

  group('parse', () {
    test('reads a consumer', () {
      final lockfile = parse(consumer);

      expect(lockfile.kind, DatasetKind.consumer);
      expect(lockfile.repo, 'DataDog/ffe-system-test-data');
      expect(lockfile.commit, commit);
      expect(lockfile.source, 'precomputed-assignments');
      expect(lockfile.branch, isNull);
      expect(lockfile.files, {'cases/all-types.json': hashA});
    });

    test('reads a producer', () {
      final lockfile = parse(producer);

      expect(lockfile.kind, DatasetKind.producer);
      expect(lockfile.branch, 'snapshots');
      expect(lockfile.prefix, 'flutter');
      expect(lockfile.commit, isNull);
    });

    test('allows a consumer to read the root of its repository', () {
      expect(parse({...consumer, 'source': ''}).source, '');
    });

    test('includes the path in errors', () {
      expect(
        () => Lockfile.parse('{}', path: 'external_data/x.lock.json'),
        throwsA(
          isA<LockfileException>()
              .having((e) => e.path, 'path', 'external_data/x.lock.json')
              .having((e) => '$e', 'toString', contains('x.lock.json')),
        ),
      );
    });

    for (final (name, text, message) in [
      ('non-JSON', '{"repo": ', 'not valid JSON'),
      ('a JSON array', '[]', 'JSON object'),
    ]) {
      test('rejects $name', () {
        expect(() => Lockfile.parse(text), throwsInvalid(message));
      });
    }

    for (final (name, json, message) in [
      ('a missing key', {...consumer}..remove('dest'), 'dest'),
      ('an unknown key', {...consumer, 'dset': 'x'}, 'dset'),
      ('an unknown kind', {...consumer, 'kind': 'mirror'}, 'mirror'),
      (
        'a non-string hash',
        {
          ...consumer,
          'files': {'a.json': 1},
        },
        '"files"',
      ),
      (
        'a repo without owner',
        {...consumer, 'repo': 'ffe-system-test-data'},
        '"repo"',
      ),
      (
        'an uppercase hash',
        {
          ...consumer,
          'files': {'a.json': 'A' * 64},
        },
        'sha256',
      ),
      (
        'a non-hex hash',
        {
          ...consumer,
          'files': {'a.json': 'g' * 64},
        },
        'sha256',
      ),
      (
        'a sha1 hash',
        {
          ...consumer,
          'files': {'a.json': 'a' * 40},
        },
        'sha256',
      ),
      ('an absolute dest', {...consumer, 'dest': '/tmp/x'}, 'relative'),
      (
        'a dest escaping the repository',
        {...consumer, 'dest': 'packages/../../x'},
        'normalized',
      ),
      (
        'paths that differ only in case',
        {
          ...consumer,
          'files': {'cases/a.json': hashA, 'cases/A.json': hashA},
        },
        'same path',
      ),
      (
        'folders that differ only in case',
        {
          ...consumer,
          'files': {'Cases/a.json': hashA, 'cases/b.json': hashA},
        },
        '"Cases" and "cases"',
      ),
      (
        'a backslash path',
        {
          ...consumer,
          'files': {r'cases\a.json': hashA},
        },
        '"/" separators',
      ),
      (
        'a path with an empty segment',
        {
          ...consumer,
          'files': {'cases//a.json': hashA},
        },
        'normalized',
      ),
      (
        'a consumer without commit',
        {...consumer}..remove('commit'),
        '"commit"',
      ),
      (
        'a consumer with a short commit',
        {...consumer, 'commit': 'abc123'},
        '"commit"',
      ),
      (
        'a consumer without source',
        {...consumer}..remove('source'),
        '"source"',
      ),
      (
        'a consumer with a prefix',
        {...consumer, 'prefix': 'flutter'},
        '"prefix"',
      ),
      (
        'a producer pinning a commit',
        {...producer, 'commit': commit},
        'content-addressed',
      ),
      ('a producer with a source', {...producer, 'source': 'x'}, '"source"'),
      (
        'a producer without branch',
        {...producer}..remove('branch'),
        '"branch"',
      ),
      (
        'a producer without prefix',
        {...producer}..remove('prefix'),
        '"prefix"',
      ),
      ('an empty branch', {...consumer, 'branch': ''}, '"branch"'),
      (
        'a repo with three segments',
        {...consumer, 'repo': 'DataDog/ffe/x'},
        '"repo"',
      ),
      ('a repo with an empty owner', {...consumer, 'repo': '/ffe'}, '"repo"'),
    ]) {
      test('rejects $name', () {
        expect(() => parse(json), throwsInvalid(message));
      });
    }
  });

  group('encode', () {
    test('sorts files and ends with a newline', () {
      final lockfile = parse({
        ...producer,
        'files': {'z.png': hashB, 'a.png': hashA},
      });

      final text = lockfile.encode();

      expect(text, endsWith('}\n'));
      expect(text.indexOf('"a.png"'), lessThan(text.indexOf('"z.png"')));
      expect(lockfile.files.keys, ['a.png', 'z.png']);
    });

    test('writes one file per line and omits unset fields', () {
      expect(
        parse(producer).encode(),
        '{\n'
        '  "repo": "DataDog/dd-mobile-session-replay-snapshots",\n'
        '  "kind": "producer",\n'
        '  "branch": "snapshots",\n'
        '  "prefix": "flutter",\n'
        '  "dest": "packages/datadog_session_replay/example/golden_test/goldens/png",\n'
        '  "files": {\n'
        '    "checkboxes.png": "$hashA"\n'
        '  }\n'
        '}\n',
      );
    });

    for (final (name, json) in [
      ('consumer', consumer),
      ('producer', producer),
    ]) {
      test('round-trips a $name', () {
        final text = parse(json).encode();

        expect(Lockfile.parse(text).encode(), text);
      });
    }

    test('files are unmodifiable', () {
      expect(() => parse(consumer).files['x'] = hashA, throwsUnsupportedError);
    });
  });

  group('ref', () {
    test('is the commit of a consumer', () {
      expect(parse(consumer).ref, commit);
    });

    test('is the branch of a producer', () {
      expect(parse(producer).ref, 'snapshots');
    });
  });

  group('remotePath', () {
    test('is under the source of a consumer', () {
      expect(
        parse(consumer).remotePath('cases/all-types.json'),
        'precomputed-assignments/cases/all-types.json',
      );
    });

    test('is the path for a consumer reading the repository root', () {
      expect(
        parse({...consumer, 'source': ''}).remotePath('cases/all-types.json'),
        'cases/all-types.json',
      );
    });

    test(
      'is <prefix>/<first hash char>/<sha256>.<extension> for a producer',
      () {
        final lockfile = parse({
          ...producer,
          'files': {'nested/checkboxes.png': hashB},
        });

        expect(
          lockfile.remotePath('nested/checkboxes.png'),
          'flutter/b/$hashB.png',
        );
      },
    );

    test('rejects files not in the lockfile', () {
      expect(() => parse(producer).remotePath('x.png'), throwsArgumentError);
    });
  });

  group('PathProblem.of', () {
    for (final (path, problem) in [
      ('cases/a.json', null),
      ('', PathProblem.empty),
      (r'cases\a.json', PathProblem.backslash),
      ('/tmp/a.json', PathProblem.absolute),
      ('cases//a.json', PathProblem.notNormalized),
      ('cases/./a.json', PathProblem.notNormalized),
      ('../a.json', PathProblem.notNormalized),
    ]) {
      test('returns $problem for "$path"', () {
        expect(PathProblem.of(path), problem);
      });
    }
  });

  group('DirectoryOverlap', () {
    for (final (first, second, expected) in [
      ('/repo/data', '/repo/data', true),
      ('/repo/data', '/repo/data/nested', true),
      ('/repo/data/nested', '/repo/data', true),
      ('/repo/data', '/repo/Data', true),
      ('/repo/Data', '/repo/data/nested', true),
      ('/repo/data', '/repo/data2', false),
      ('/repo/data', '/repo/other', false),
    ]) {
      test('is $expected for $first and $second', () {
        expect(Directory(first).overlaps(Directory(second)), expected);
      });
    }
  });

  group('Lockfile.readAll', () {
    late Directory root;

    setUp(() => root = Directory.systemTemp.createTempSync('external_data_'));
    tearDown(() => root.deleteSync(recursive: true));

    void writeLockfile(String name, Map<String, dynamic> json) {
      File(p.join(root.path, lockfilesDirectory, name))
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode(json));
    }

    test('is empty without a external_data folder', () {
      expect(Lockfile.readAll(root), isEmpty);
    });

    test('reads lockfiles by dataset name, sorted', () {
      writeLockfile('sr_goldens.lock.json', producer);
      writeLockfile('flags_precomputed.lock.json', consumer);
      writeLockfile('README.md', {});

      final lockfiles = Lockfile.readAll(root);

      expect(lockfiles.keys, ['flags_precomputed', 'sr_goldens']);
      expect(lockfiles['sr_goldens']?.kind, DatasetKind.producer);
    });

    for (final (name, first, second) in [
      ('the same dest', 'fixtures/data', 'fixtures/data'),
      ('a dest inside another', 'fixtures', 'fixtures/data'),
      ('a dest containing another', 'fixtures/data', 'fixtures'),
      ('a dest differing only in case', 'fixtures/data', 'fixtures/Data'),
    ]) {
      test('rejects $name', () {
        writeLockfile('a.lock.json', {...consumer, 'dest': first});
        writeLockfile('b.lock.json', {...producer, 'dest': second});

        expect(
          () => Lockfile.readAll(root),
          throwsInvalid('overlaps the dest'),
        );
      });
    }

    test('accepts dests that only share a prefix', () {
      writeLockfile('a.lock.json', {...consumer, 'dest': 'fixtures/data'});
      writeLockfile('b.lock.json', {...producer, 'dest': 'fixtures/data2'});

      expect(Lockfile.readAll(root).keys, ['a', 'b']);
    });

    test('fails on an invalid lockfile, naming it', () {
      writeLockfile('broken.lock.json', {...consumer}..remove('commit'));

      expect(
        () => Lockfile.readAll(root),
        throwsA(
          isA<LockfileException>().having(
            (e) => e.path,
            'path',
            endsWith('broken.lock.json'),
          ),
        ),
      );
    });
  });
}
