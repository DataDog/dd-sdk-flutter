// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:convert';
import 'dart:io';

import 'package:ci_helpers/test_data/lockfile.dart';
import 'package:path/path.dart' as p;
import 'package:test/test.dart';

final _commit = 'a' * 40;
final _hashA = 'a' * 64;
final _hashB = 'b' * 64;

Map<String, dynamic> _consumer() => {
  'repo': 'DataDog/ffe-system-test-data',
  'kind': 'consumer',
  'commit': _commit,
  'source': 'precomputed-assignments',
  'dest': 'packages/datadog_flags/test/fixtures/precomputed',
  'files': {'cases/all-types.json': _hashA},
};

Map<String, dynamic> _producer() => {
  'repo': 'DataDog/dd-mobile-session-replay-snapshots',
  'kind': 'producer',
  'branch': 'snapshots',
  'prefix': 'flutter',
  'dest': 'packages/datadog_session_replay/example/golden_test/goldens/png',
  'files': {'checkboxes.png': _hashA},
};

Lockfile _parse(Map<String, dynamic> json) => Lockfile.parse(jsonEncode(json));

Matcher _invalid(String message) => throwsA(
  isA<LockfileException>().having(
    (e) => e.message,
    'message',
    contains(message),
  ),
);

void main() {
  group('parse', () {
    test('reads a consumer', () {
      final lockfile = _parse(_consumer());

      expect(lockfile.kind, DatasetKind.consumer);
      expect(lockfile.repo, 'DataDog/ffe-system-test-data');
      expect(lockfile.commit, _commit);
      expect(lockfile.source, 'precomputed-assignments');
      expect(lockfile.branch, isNull);
      expect(lockfile.files, {'cases/all-types.json': _hashA});
    });

    test('reads a producer', () {
      final lockfile = _parse(_producer());

      expect(lockfile.kind, DatasetKind.producer);
      expect(lockfile.branch, 'snapshots');
      expect(lockfile.prefix, 'flutter');
      expect(lockfile.commit, isNull);
    });

    test('allows a consumer to read the root of its repository', () {
      expect(_parse(_consumer()..['source'] = '').source, '');
    });

    test('includes the path in errors', () {
      expect(
        () => Lockfile.parse('{}', path: 'test_data/x.lock.json'),
        throwsA(
          isA<LockfileException>()
              .having((e) => e.path, 'path', 'test_data/x.lock.json')
              .having((e) => '$e', 'toString', contains('x.lock.json')),
        ),
      );
    });

    final invalid = <String, (Map<String, dynamic> Function(), String)>{
      'non-JSON': (() => throw UnimplementedError(), 'not valid JSON'),
      'a missing key': (() => _consumer()..remove('dest'), 'dest'),
      'an unknown key': (() => _consumer()..['dset'] = 'x', 'dset'),
      'an unknown kind': (() => _consumer()..['kind'] = 'mirror', 'mirror'),
      'a non-string hash': (
        () => _consumer()..['files'] = {'a.json': 1},
        'unexpected value type',
      ),
      'a repo without owner': (
        () => _consumer()..['repo'] = 'ffe-system-test-data',
        '"repo"',
      ),
      'an uppercase hash': (
        () => _consumer()..['files'] = {'a.json': 'A' * 64},
        'sha256',
      ),
      'a sha1 hash': (
        () => _consumer()..['files'] = {'a.json': 'a' * 40},
        'sha256',
      ),
      'an absolute dest': (() => _consumer()..['dest'] = '/tmp/x', 'relative'),
      'a dest escaping the repository': (
        () => _consumer()..['dest'] = 'packages/../../x',
        'normalized',
      ),
      'a backslash path': (
        () => _consumer()..['files'] = {r'cases\a.json': _hashA},
        '"/" separators',
      ),
      'a path with an empty segment': (
        () => _consumer()..['files'] = {'cases//a.json': _hashA},
        'normalized',
      ),
      'a consumer without commit': (
        () => _consumer()..remove('commit'),
        '"commit"',
      ),
      'a consumer with a short commit': (
        () => _consumer()..['commit'] = 'abc123',
        '"commit"',
      ),
      'a consumer without source': (
        () => _consumer()..remove('source'),
        '"source"',
      ),
      'a consumer with a prefix': (
        () => _consumer()..['prefix'] = 'flutter',
        '"prefix"',
      ),
      'a producer pinning a commit': (
        () => _producer()..['commit'] = _commit,
        'content-addressed',
      ),
      'a producer with a source': (
        () => _producer()..['source'] = 'x',
        '"source"',
      ),
      'a producer without branch': (
        () => _producer()..remove('branch'),
        '"branch"',
      ),
      'a producer without prefix': (
        () => _producer()..remove('prefix'),
        '"prefix"',
      ),
      'an empty branch': (() => _consumer()..['branch'] = '', '"branch"'),
    };
    for (final MapEntry(key: name, value: (json, message)) in invalid.entries) {
      test('rejects $name', () {
        if (name == 'non-JSON') {
          expect(() => Lockfile.parse('{"repo": '), _invalid(message));
        } else {
          expect(() => _parse(json()), _invalid(message));
        }
      });
    }

    test('rejects a JSON array', () {
      expect(() => Lockfile.parse('[]'), _invalid('JSON object'));
    });
  });

  group('encode', () {
    test('sorts files and ends with a newline', () {
      final lockfile = _parse(
        _producer()..['files'] = {'z.png': _hashB, 'a.png': _hashA},
      );

      final text = lockfile.encode();

      expect(text, endsWith('}\n'));
      expect(text.indexOf('"a.png"'), lessThan(text.indexOf('"z.png"')));
      expect(lockfile.files.keys, ['a.png', 'z.png']);
    });

    test('writes one file per line and omits unset fields', () {
      expect(
        _parse(_producer()).encode(),
        '{\n'
        '  "repo": "DataDog/dd-mobile-session-replay-snapshots",\n'
        '  "kind": "producer",\n'
        '  "branch": "snapshots",\n'
        '  "prefix": "flutter",\n'
        '  "dest": "packages/datadog_session_replay/example/golden_test/goldens/png",\n'
        '  "files": {\n'
        '    "checkboxes.png": "$_hashA"\n'
        '  }\n'
        '}\n',
      );
    });

    test('round-trips', () {
      for (final json in [_consumer(), _producer()]) {
        final text = _parse(json).encode();
        expect(Lockfile.parse(text).encode(), text);
      }
    });

    test('files are unmodifiable', () {
      expect(
        () => _parse(_consumer()).files['x'] = _hashA,
        throwsUnsupportedError,
      );
    });
  });

  group('storePath', () {
    test('is <prefix>/<first hash char>/<sha256>.<extension>', () {
      final lockfile = _parse(
        _producer()..['files'] = {'nested/checkboxes.png': _hashB},
      );

      expect(
        lockfile.storePath('nested/checkboxes.png'),
        'flutter/b/$_hashB.png',
      );
    });

    test('rejects unknown files and consumers', () {
      expect(() => _parse(_producer()).storePath('x.png'), throwsArgumentError);
      expect(
        () => _parse(_consumer()).storePath('cases/all-types.json'),
        throwsArgumentError,
      );
    });
  });

  group('readLockfiles', () {
    late Directory root;

    setUp(() => root = Directory.systemTemp.createTempSync('test_data_'));
    tearDown(() => root.deleteSync(recursive: true));

    void writeLockfile(String name, Map<String, dynamic> json) {
      File(p.join(root.path, lockfilesDirectory, name))
        ..createSync(recursive: true)
        ..writeAsStringSync(jsonEncode(json));
    }

    test('is empty without a test_data folder', () {
      expect(readLockfiles(root), isEmpty);
    });

    test('reads lockfiles by dataset name, sorted', () {
      writeLockfile('sr_goldens.lock.json', _producer());
      writeLockfile('flags_precomputed.lock.json', _consumer());
      writeLockfile('README.md', {});

      final lockfiles = readLockfiles(root);

      expect(lockfiles.keys, ['flags_precomputed', 'sr_goldens']);
      expect(lockfiles['sr_goldens']!.kind, DatasetKind.producer);
    });

    test('fails on an invalid lockfile, naming it', () {
      writeLockfile('broken.lock.json', _consumer()..remove('commit'));

      expect(
        () => readLockfiles(root),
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
