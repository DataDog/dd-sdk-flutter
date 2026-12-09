// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:ci_helpers/test_data/backend.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
import 'package:tar/tar.dart';
import 'package:test/test.dart';

class _MockBackend extends Mock implements TestDataBackend {}

void main() {
  const repo = 'DataDog/dd-mobile-session-replay-snapshots';

  Future<List<int>> gzippedTar(Map<String, String> files) async {
    final entries = <TarEntry>[
      TarEntry.data(
        TarHeader(
          name: 'DataDog-snapshots-abc1234/',
          typeFlag: TypeFlag.dir,
          mode: 493,
        ),
        const [],
      ),
      for (final MapEntry(key: path, value: content) in files.entries)
        TarEntry.data(
          TarHeader(name: 'DataDog-snapshots-abc1234/$path', mode: 420),
          utf8.encode(content),
        ),
    ];
    final bytes = await Stream.fromIterable(
      entries,
    ).transform(tarWriter).transform(gzip.encoder).expand((b) => b).toList();
    return bytes;
  }

  Map<String, String> decode(Map<String, Uint8List> files) =>
      files.map((path, bytes) => MapEntry(path, utf8.decode(bytes)));

  group('GitHubTarballBackend', () {
    test('reads the requested files from the tarball', () async {
      late http.BaseRequest request;
      final tarball = await gzippedTar({
        'flutter/a/a.png': 'a',
        'flutter/b/b.png': 'b',
        'ios/0/0.png': 'ios',
      });
      final backend = GitHubTarballBackend(
        token: 'secret',
        client: MockClient((r) async {
          request = r;
          return http.Response.bytes(tarball, 200);
        }),
      );

      final files = await backend.readFiles(repo, 'snapshots', {
        'flutter/a/a.png',
        'flutter/c/missing.png',
      });

      expect(decode(files), {'flutter/a/a.png': 'a'});
      expect(
        request.url,
        Uri.parse('https://api.github.com/repos/$repo/tarball/snapshots'),
      );
      expect(request.headers['Authorization'], 'Bearer secret');
    });

    test('keeps files spanning many chunks intact', () async {
      var seed = 1;
      final large = String.fromCharCodes(
        List.generate(2 << 20, (_) => 97 + (seed = seed * 31 % 1000003) % 26),
      );
      final tarball = await gzippedTar({'large.png': large, 'after.png': 'x'});
      final backend = GitHubTarballBackend(
        token: 'secret',
        // Small chunks, like a real response, so the reader reuses buffers.
        client: MockClient.streaming(
          (_, _) async => http.StreamedResponse(
            Stream.fromIterable([
              for (var i = 0; i < tarball.length; i += 1024)
                tarball.sublist(i, (i + 1024).clamp(0, tarball.length)),
            ]),
            200,
          ),
        ),
      );

      final files = await backend.readFiles(repo, 'snapshots', {
        'large.png',
        'after.png',
      });

      expect(decode(files), {'large.png': large, 'after.png': 'x'});
    });

    test('fails on an HTTP error', () async {
      final backend = GitHubTarballBackend(
        token: 'secret',
        client: MockClient((_) async => http.Response('Not Found', 404)),
      );

      expect(
        backend.readFiles(repo, 'snapshots', {'a'}),
        throwsA(
          isA<BackendException>().having(
            (e) => e.message,
            'message',
            allOf(contains('HTTP 404'), contains('Not Found')),
          ),
        ),
      );
    });

    test('fails when the download takes too long', () async {
      final backend = GitHubTarballBackend(
        token: 'secret',
        timeout: const Duration(milliseconds: 10),
        client: MockClient((_) => Completer<http.Response>().future),
      );

      expect(
        backend.readFiles(repo, 'snapshots', {'a'}),
        throwsA(isA<BackendException>()),
      );
    });
  });

  group('GitBackend', () {
    late Directory directory;
    late GitBackend backend;
    late String commit;

    Future<String> git(String repository, List<String> arguments) async {
      final result = await Process.run('git', [
        '-c',
        'user.email=t@t',
        '-c',
        'user.name=t',
        ...arguments,
      ], workingDirectory: repository);
      if (result.exitCode != 0) fail('git $arguments: ${result.stderr}');
      return '${result.stdout}'.trim();
    }

    Future<String> commitFiles(
      String repository,
      Map<String, String> files,
    ) async {
      for (final MapEntry(key: path, value: content) in files.entries) {
        File(p.join(repository, path))
          ..createSync(recursive: true)
          ..writeAsStringSync(content);
      }
      await git(repository, ['add', '-A']);
      await git(repository, ['commit', '-q', '-m', 'files']);
      return git(repository, ['rev-parse', 'HEAD']);
    }

    setUp(() async {
      directory = Directory.systemTemp.createTempSync('git_backend_');
      final upstream = p.join(directory.path, 'upstream');
      Directory(upstream).createSync();
      await git(upstream, ['init', '-q', '-b', 'snapshots']);
      // What GitHub allows, and local repositories don't by default.
      await git(upstream, ['config', 'uploadpack.allowFilter', 'true']);
      await git(upstream, ['config', 'uploadpack.allowAnySHA1InWant', 'true']);
      commit = await commitFiles(upstream, {
        'flutter/a/a.png': 'a',
        'flutter/b/with space.png': 'b',
        'ios/0/0.png': 'ios',
      });
      await commitFiles(upstream, {'flutter/a/a.png': 'a2'});
      backend = GitBackend(urlFor: (repo) => Uri.file(upstream).toString());
    });
    tearDown(() => directory.deleteSync(recursive: true));

    test('reads the requested files at a branch', () async {
      final files = await backend.readFiles(repo, 'snapshots', {
        'flutter/a/a.png',
        'flutter/b/with space.png',
        'flutter/c/missing.png',
      });

      expect(decode(files), {
        'flutter/a/a.png': 'a2',
        'flutter/b/with space.png': 'b',
      });
    });

    test('reads the requested files at a commit', () async {
      final files = await backend.readFiles(repo, commit, {'flutter/a/a.png'});

      expect(decode(files), {'flutter/a/a.png': 'a'});
    });

    test('returns nothing when no file exists', () async {
      expect(await backend.readFiles(repo, 'snapshots', {'nope'}), isEmpty);
    });

    test('fails on an unknown ref, cleaning up', () async {
      final before = Directory.systemTemp
          .listSync()
          .where((e) => p.basename(e.path).startsWith('test_data_git_'))
          .length;

      await expectLater(
        backend.readFiles(repo, 'no-such-branch', {'a'}),
        throwsA(
          isA<BackendException>().having(
            (e) => e.message,
            'message',
            contains('git fetch'),
          ),
        ),
      );
      expect(
        Directory.systemTemp
            .listSync()
            .where((e) => p.basename(e.path).startsWith('test_data_git_'))
            .length,
        before,
      );
    });
  });

  group('RetryingBackend', () {
    late _MockBackend inner;
    late List<Duration> sleeps;
    late RetryingBackend backend;
    final result = {
      'a': Uint8List.fromList([1]),
    };

    setUp(() {
      inner = _MockBackend();
      sleeps = [];
      backend = RetryingBackend(inner, sleep: (d) async => sleeps.add(d));
    });

    test('returns the first success', () async {
      var calls = 0;
      when(() => inner.readFiles(repo, 'snapshots', {'a'})).thenAnswer((_) {
        calls++;
        if (calls < 3) throw BackendException('flaky');
        return Future.value(result);
      });

      expect(await backend.readFiles(repo, 'snapshots', {'a'}), result);
      expect(calls, 3);
      expect(sleeps, [const Duration(seconds: 2), const Duration(seconds: 2)]);
    });

    test('gives up after 3 attempts', () async {
      when(
        () => inner.readFiles(repo, 'snapshots', {'a'}),
      ).thenThrow(BackendException('down'));

      await expectLater(
        backend.readFiles(repo, 'snapshots', {'a'}),
        throwsA(
          isA<BackendException>().having(
            (e) => e.message,
            'message',
            allOf(contains('after 3 attempts'), contains('down')),
          ),
        ),
      );
      verify(() => inner.readFiles(repo, 'snapshots', {'a'})).called(3);
    });
  });

  group('backendFromEnvironment', () {
    test('uses the GitHub API with GH_TOKEN', () {
      final backend = backendFromEnvironment(environment: {'GH_TOKEN': 't'});

      expect(
        (backend as RetryingBackend).backend,
        isA<GitHubTarballBackend>().having((b) => b.token, 'token', 't'),
      );
    });

    for (final (name, environment) in [
      ('without GH_TOKEN', <String, String>{}),
      ('with an empty GH_TOKEN', {'GH_TOKEN': ''}),
    ]) {
      test('uses git $name', () {
        final backend = backendFromEnvironment(environment: environment);

        expect((backend as RetryingBackend).backend, isA<GitBackend>());
      });
    }
  });
}
