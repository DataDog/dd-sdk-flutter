// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:external_data/backend.dart';
import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:mocktail/mocktail.dart';
import 'package:path/path.dart' as p;
import 'package:tar/tar.dart';
import 'package:test/test.dart';

class _MockBackend extends Mock implements ExternalDataBackend {}

class _MockHttpClient extends Mock implements http.Client {}

void main() {
  final logger = Logger('test');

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
    final sha = 'd' * 40;
    late List<http.BaseRequest> requests;

    setUpAll(() => registerFallbackValue(http.Request('GET', Uri())));
    setUp(() => requests = []);

    /// An [http.Client] whose requests [respond] answers.
    http.Client clientAnswering(
      Future<http.StreamedResponse> Function(http.BaseRequest request) respond,
    ) {
      final client = _MockHttpClient();
      when(() => client.send(any())).thenAnswer(
        (invocation) =>
            respond(invocation.positionalArguments.single as http.BaseRequest),
      );
      return client;
    }

    /// Resolves every ref to [sha], and serves [tarball] in small chunks, like
    /// a real response, so the tar reader reuses its buffers.
    http.Client gitHub(List<int> tarball, {int tarballStatus = 200}) =>
        clientAnswering((request) async {
          requests.add(request);
          if (request.url.path.contains('/commits/')) {
            return http.StreamedResponse(Stream.value(utf8.encode(sha)), 200);
          }
          return http.StreamedResponse(
            Stream.fromIterable([
              for (var i = 0; i < tarball.length; i += 1024)
                tarball.sublist(i, (i + 1024).clamp(0, tarball.length)),
            ]),
            tarballStatus,
          );
        });

    test(
      'reads the requested files at the commit their ref resolves to',
      () async {
        final backend = GitHubTarballBackend(
          logger: logger,
          token: 'secret',
          client: gitHub(
            await gzippedTar({
              'flutter/a/a.png': 'a',
              'flutter/b/b.png': 'b',
              'ios/0/0.png': 'ios',
            }),
          ),
        );

        final files = await backend.readFiles(repo, 'snapshots', {
          'flutter/a/a.png',
          'flutter/c/missing.png',
        });

        expect(decode(files), {'flutter/a/a.png': 'a'});
        expect(requests.map((r) => r.url.path), [
          '/repos/$repo/commits/snapshots',
          '/repos/$repo/tarball/$sha',
        ]);
        expect(
          requests.map((r) => r.headers['Authorization']),
          everyElement('Bearer secret'),
        );
      },
    );

    test('keeps files spanning many chunks intact', () async {
      var seed = 1;
      final large = String.fromCharCodes(
        List.generate(2 << 20, (_) => 97 + (seed = seed * 31 % 1000003) % 26),
      );
      final backend = GitHubTarballBackend(
        logger: logger,
        token: 'secret',
        client: gitHub(
          await gzippedTar({'large.png': large, 'after.png': 'x'}),
        ),
      );

      final files = await backend.readFiles(repo, 'snapshots', {
        'large.png',
        'after.png',
      });

      expect(decode(files), {'large.png': large, 'after.png': 'x'});
    });

    test('reads a directory, with the commit its ref resolves to', () async {
      final backend = GitHubTarballBackend(
        logger: logger,
        token: 'secret',
        client: gitHub(
          await gzippedTar({
            'cases/a.json': 'a',
            'cases/nested/b.json': 'b',
            'casesque/c.json': 'c',
            'README.md': 'readme',
          }),
        ),
      );

      final snapshot = await backend.readDirectory(repo, 'HEAD', 'cases');

      expect(snapshot.commit, sha);
      expect(decode(snapshot.files), {'a.json': 'a', 'nested/b.json': 'b'});
    });

    test('fails to resolve an unknown ref', () async {
      final backend = GitHubTarballBackend(
        logger: logger,
        token: 'secret',
        client: clientAnswering(
          (_) async => http.StreamedResponse(
            Stream.value(utf8.encode('No commit')),
            422,
          ),
        ),
      );

      expect(
        backend.readFiles(repo, 'nope', {'a'}),
        throwsA(
          isA<BackendException>().having(
            (e) => e.message,
            'message',
            allOf(contains('Resolving nope'), contains('HTTP 422')),
          ),
        ),
      );
    });

    for (final (status, transient) in [
      (404, false),
      (403, false),
      (429, false),
      (503, true),
    ]) {
      test('marks HTTP $status as ${transient ? '' : 'not '}transient', () {
        final backend = GitHubTarballBackend(
          logger: logger,
          token: 'secret',
          client: gitHub(utf8.encode('Error'), tarballStatus: status),
        );

        expect(
          backend.readFiles(repo, 'snapshots', {'a'}),
          throwsA(
            isA<BackendException>()
                .having(
                  (e) => e.message,
                  'message',
                  allOf(contains('Downloading'), contains('HTTP $status')),
                )
                .having((e) => e.isTransient, 'isTransient', transient),
          ),
        );
      });
    }

    for (final stage in ['commits', 'tarball']) {
      test('aborts the $stage request when it takes too long', () async {
        final aborted = Completer<void>();
        final backend = GitHubTarballBackend(
          logger: logger,
          token: 'secret',
          timeout: const Duration(milliseconds: 10),
          client: clientAnswering((request) async {
            if (!request.url.path.contains('/$stage/')) {
              return http.StreamedResponse(Stream.value(utf8.encode(sha)), 200);
            }
            final body = StreamController<List<int>>();
            if (request case http.Abortable(:final abortTrigger?)) {
              unawaited(
                abortTrigger.then((_) {
                  aborted.complete();
                  body
                    ..addError(http.RequestAbortedException(request.url))
                    ..close();
                }),
              );
            }
            return http.StreamedResponse(body.stream, 200);
          }),
        );

        await expectLater(
          backend.readFiles(repo, 'snapshots', {'a'}),
          throwsA(
            isA<BackendException>().having(
              (e) => e.message,
              'message',
              contains('took more than'),
            ),
          ),
        );
        await aborted.future.timeout(const Duration(seconds: 1));
      });
    }

    test('fails when the download takes too long', () async {
      final backend = GitHubTarballBackend(
        logger: logger,
        token: 'secret',
        timeout: const Duration(milliseconds: 10),
        client: clientAnswering(
          (_) => Completer<http.StreamedResponse>().future,
        ),
      );

      expect(
        backend.readFiles(repo, 'snapshots', {'a'}),
        throwsA(isA<BackendException>()),
      );
    });
  });

  // The Windows CI image's git (2.26) predates `git init -b` and
  // `git fetch --stdin`, which these need.
  group('GitBackend', () {
    late Directory directory;
    late GitBackend backend;
    late String commit;
    late String head;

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
      head = await commitFiles(upstream, {'flutter/a/a.png': 'a2'});
      backend = GitBackend(
        logger: logger,
        urlFor: (repo) => Uri.file(upstream).toString(),
      );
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

    test('reads a directory at a branch, with its commit', () async {
      final snapshot = await backend.readDirectory(
        repo,
        'snapshots',
        'flutter',
      );

      expect(snapshot.commit, head);
      expect(decode(snapshot.files), {
        'a/a.png': 'a2',
        'b/with space.png': 'b',
      });
    });

    test('reads the root at the default branch', () async {
      final snapshot = await backend.readDirectory(repo, 'HEAD', '');

      expect(snapshot.commit, head);
      expect(snapshot.files.keys, {
        'flutter/a/a.png',
        'flutter/b/with space.png',
        'ios/0/0.png',
      });
    });

    test('reads a local checkout by path', () async {
      final checkout = GitBackend(
        logger: logger,
        urlFor: (_) => p.join(directory.path, 'upstream'),
      );

      final snapshot = await checkout.readDirectory(repo, 'HEAD', 'ios');

      expect(decode(snapshot.files), {'0/0.png': 'ios'});
    });

    test('reads files as stored, whatever core.autocrlf says', () async {
      final upstream = p.join(directory.path, 'upstream');
      await commitFiles(upstream, {'cases/lines.json': 'a\nb\n'});
      final converting = GitBackend(
        logger: logger,
        urlFor: (_) => Uri.file(upstream).toString(),
        environment: {
          'GIT_CONFIG_COUNT': '1',
          'GIT_CONFIG_KEY_0': 'core.autocrlf',
          'GIT_CONFIG_VALUE_0': 'true',
        },
      );

      final files = await converting.readFiles(repo, 'snapshots', {
        'cases/lines.json',
      });

      expect(decode(files), {'cases/lines.json': 'a\nb\n'});
    });

    test('skips links, as the GitHub tarball does', () async {
      final upstream = p.join(directory.path, 'upstream');
      Link(p.join(upstream, 'ios', 'link.png')).createSync('0.png');
      await git(upstream, ['add', '-A']);
      await git(upstream, ['commit', '-q', '-m', 'link']);

      final snapshot = await backend.readDirectory(repo, 'snapshots', 'ios');

      expect(snapshot.files.keys, ['0/0.png']);
    }, testOn: '!windows');

    test('pins the commit an annotated tag points to', () async {
      final upstream = p.join(directory.path, 'upstream');
      await git(upstream, ['tag', '-a', 'v1', '-m', 'v1', commit]);

      final snapshot = await backend.readDirectory(repo, 'v1', 'ios');

      expect(snapshot.commit, commit);
    });

    test('returns nothing when no file exists', () async {
      expect(await backend.readFiles(repo, 'snapshots', {'nope'}), isEmpty);
    });

    test('marks a failed connection as transient', () async {
      final unreachable = GitBackend(
        logger: logger,
        urlFor: (_) => 'http://127.0.0.1:1/store.git',
      );

      await expectLater(
        unreachable.readFiles(repo, 'main', {'a'}),
        throwsA(
          isA<BackendException>().having(
            (e) => e.isTransient,
            'isTransient',
            isTrue,
          ),
        ),
      );
    });

    test('fails on an unknown ref, cleaning up', () async {
      final before = Directory.systemTemp
          .listSync()
          .where((e) => p.basename(e.path).startsWith('external_data_git_'))
          .length;

      await expectLater(
        backend.readFiles(repo, 'no-such-branch', {'a'}),
        throwsA(
          isA<BackendException>()
              .having((e) => e.message, 'message', contains('git fetch'))
              .having((e) => e.isTransient, 'isTransient', isFalse),
        ),
      );
      expect(
        Directory.systemTemp
            .listSync()
            .where((e) => p.basename(e.path).startsWith('external_data_git_'))
            .length,
        before,
      );
    });
  }, testOn: '!windows');

  // The Windows CI image's git (2.26) predates `git init -b` and
  // `git fetch --stdin`, which these need.
  group('GitBackend.writeFiles', () {
    late Directory directory;
    late String store;
    late GitBackend backend;
    const identity = {
      'GIT_AUTHOR_NAME': 't',
      'GIT_AUTHOR_EMAIL': 't@t',
      'GIT_COMMITTER_NAME': 't',
      'GIT_COMMITTER_EMAIL': 't@t',
    };

    Future<String> git(
      List<String> arguments, {
      String? workingDirectory,
    }) async {
      final result = await Process.run(
        'git',
        arguments,
        workingDirectory: workingDirectory ?? store,
        environment: identity,
      );
      if (result.exitCode != 0) fail('git $arguments: ${result.stderr}');
      return '${result.stdout}'.trim();
    }

    setUp(() async {
      directory = Directory.systemTemp.createTempSync('git_write_');
      store = p.join(directory.path, 'store.git');
      await git([
        'init',
        '-q',
        '--bare',
        '-b',
        'snapshots',
        store,
      ], workingDirectory: directory.path);
      await git(['config', 'uploadpack.allowFilter', 'true']);
      final seed = p.join(directory.path, 'seed');
      File(p.join(seed, 'ios', '0', 'old.png'))
        ..createSync(recursive: true)
        ..writeAsStringSync('ios');
      await git(['init', '-q', '-b', 'snapshots'], workingDirectory: seed);
      await git(['add', '-A'], workingDirectory: seed);
      await git(['commit', '-q', '-m', 'seed'], workingDirectory: seed);
      await git(['push', '-q', store, 'snapshots'], workingDirectory: seed);
      backend = GitBackend(
        logger: logger,
        urlFor: (_) => Uri.file(store).toString(),
        signCommits: false,
        environment: identity,
      );
    });
    tearDown(() => directory.deleteSync(recursive: true));

    Uint8List bytes(String content) => Uint8List.fromList(utf8.encode(content));

    test('commits the new files on top of the branch', () async {
      final added = await backend.writeFiles(repo, 'snapshots', {
        'flutter/a/a.png': bytes('a'),
        'flutter/b/b.png': Uint8List.fromList([0x89, 0x50, 0, 0xff]),
      }, message: 'Add files of goldens');

      expect(added, 2);
      expect(
        LineSplitter.split(
          await git(['ls-tree', '-r', '--name-only', 'snapshots']),
        ),
        ['flutter/a/a.png', 'flutter/b/b.png', 'ios/0/old.png'],
      );
      expect(
        await git(['log', '-1', '--format=%s', 'snapshots']),
        'Add files of goldens',
      );
      expect(await git(['rev-list', '--count', 'snapshots']), '2');
      final binary = await Process.run(
        'git',
        ['cat-file', 'blob', 'snapshots:flutter/b/b.png'],
        workingDirectory: store,
        stdoutEncoding: null,
      );
      expect(binary.stdout, [0x89, 0x50, 0, 0xff]);
    });

    test('skips files the branch already has, without committing', () async {
      await backend.writeFiles(repo, 'snapshots', {
        'flutter/a/a.png': bytes('a'),
      }, message: 'first');

      final added = await backend.writeFiles(repo, 'snapshots', {
        'flutter/a/a.png': bytes('a'),
        'ios/0/old.png': bytes('ios'),
      }, message: 'second');

      expect(added, 0);
      expect(await git(['rev-list', '--count', 'snapshots']), '2');
    });

    for (final (moment, hook) in [
      ('before it starts', 'post-index-change'),
      ('while it runs', 'pre-push'),
    ]) {
      test('marks a push that lost a race $moment as transient', () async {
        // The hook pushes another commit to the store, once.
        final hooks = Directory(p.join(directory.path, 'hooks'))..createSync();
        final seed = p.join(directory.path, 'seed');
        final script = File(p.join(hooks.path, hook))
          ..writeAsStringSync('''#!/bin/sh
[ -f "${directory.path}/raced" ] && exit 0
touch "${directory.path}/raced"
unset GIT_DIR GIT_INDEX_FILE GIT_WORK_TREE
cd "$seed" && git commit -q --allow-empty -m other && git push -q "$store" snapshots
''');
        await Process.run('chmod', ['+x', script.path]);
        final racing = GitBackend(
          logger: logger,
          urlFor: (_) => Uri.file(store).toString(),
          signCommits: false,
          environment: {
            ...identity,
            'GIT_CONFIG_COUNT': '1',
            'GIT_CONFIG_KEY_0': 'core.hooksPath',
            'GIT_CONFIG_VALUE_0': hooks.path,
          },
        );
        final files = {'flutter/a/a.png': bytes('a')};

        await expectLater(
          racing.writeFiles(repo, 'snapshots', files, message: 'mine'),
          throwsA(
            isA<BackendException>()
                .having((e) => e.message, 'message', contains('moved'))
                .having((e) => e.isTransient, 'isTransient', isTrue),
          ),
        );
        expect(
          await racing.writeFiles(repo, 'snapshots', files, message: 'mine'),
          1,
        );
        expect(
          await git(['log', '--format=%s', 'snapshots']),
          'mine\nother\nseed',
        );
      });
    }

    test('runs git in English, whatever the locale', () async {
      final hooks = Directory(p.join(directory.path, 'hooks'))..createSync();
      final locale = File(p.join(directory.path, 'locale'));
      final script = File(p.join(hooks.path, 'pre-push'))
        ..writeAsStringSync('''#!/bin/sh
printf %s "\$LC_ALL" > "${locale.path}"
''');
      await Process.run('chmod', ['+x', script.path]);
      final localized = GitBackend(
        logger: logger,
        urlFor: (_) => Uri.file(store).toString(),
        signCommits: false,
        environment: {
          ...identity,
          'LANG': 'fr_FR.UTF-8',
          'GIT_CONFIG_COUNT': '1',
          'GIT_CONFIG_KEY_0': 'core.hooksPath',
          'GIT_CONFIG_VALUE_0': hooks.path,
        },
      );

      await localized.writeFiles(repo, 'snapshots', {
        'flutter/a/a.png': bytes('a'),
      }, message: 'm');

      expect(locale.readAsStringSync(), 'C');
    });

    test('stores the bytes as given, whatever core.autocrlf says', () async {
      final converting = GitBackend(
        logger: logger,
        urlFor: (_) => Uri.file(store).toString(),
        signCommits: false,
        environment: {
          ...identity,
          'GIT_CONFIG_COUNT': '1',
          'GIT_CONFIG_KEY_0': 'core.autocrlf',
          'GIT_CONFIG_VALUE_0': 'true',
        },
      );

      await converting.writeFiles(repo, 'snapshots', {
        'cases/lines.json': bytes('a\r\nb\r\n'),
      }, message: 'm');

      expect(
        await Process.run(
          'git',
          ['cat-file', 'blob', 'snapshots:cases/lines.json'],
          workingDirectory: store,
          stdoutEncoding: null,
        ).then((r) => r.stdout),
        utf8.encode('a\r\nb\r\n'),
      );
    });

    test('refuses a path holding a link, keeping the link', () async {
      final seed = p.join(directory.path, 'seed');
      Link(p.join(seed, 'ios', '0', 'link.png')).createSync('old.png');
      await git(['add', '-A'], workingDirectory: seed);
      await git(['commit', '-q', '-m', 'link'], workingDirectory: seed);
      await git(['push', '-q', store, 'snapshots'], workingDirectory: seed);

      await expectLater(
        backend.writeFiles(repo, 'snapshots', {
          'ios/0/link.png': bytes('a'),
        }, message: 'm'),
        throwsA(
          isA<BackendException>().having(
            (e) => e.message,
            'message',
            contains('link or submodule at ios/0/link.png'),
          ),
        ),
      );
      expect(
        await git(['ls-tree', 'snapshots', 'ios/0/link.png']),
        startsWith('120000 blob'),
      );
    }, testOn: '!windows');

    test('fails on an unknown branch', () async {
      expect(
        backend.writeFiles(repo, 'nope', {'a': bytes('a')}, message: 'm'),
        throwsA(isA<BackendException>()),
      );
    });
  }, testOn: '!windows');

  group('RetryingBackend', () {
    late _MockBackend inner;
    late List<Duration> sleeps;
    late List<LogRecord> warnings;
    late RetryingBackend backend;
    final result = {
      'a': Uint8List.fromList([1]),
    };

    setUp(() {
      inner = _MockBackend();
      sleeps = [];
      warnings = [];
      final logger = Logger('retrying_test');
      final subscription = logger.onRecord
          .where((record) => record.level == Level.WARNING)
          .listen(warnings.add);
      addTearDown(subscription.cancel);
      backend = RetryingBackend(
        inner,
        sleep: (d) async => sleeps.add(d),
        logger: logger,
      );
    });

    test('returns the first success', () async {
      var calls = 0;
      when(() => inner.readFiles(repo, 'snapshots', {'a'})).thenAnswer((_) {
        calls++;
        if (calls < 3) throw BackendException('flaky', isTransient: true);
        return Future.value(result);
      });

      expect(await backend.readFiles(repo, 'snapshots', {'a'}), result);
      expect(calls, 3);
      expect(sleeps, [const Duration(seconds: 2), const Duration(seconds: 2)]);
      expect(warnings.map((record) => record.message), [
        contains('attempt 1/3'),
        contains('attempt 2/3'),
      ]);
    });

    test('gives up after 3 attempts, with the last error', () async {
      final down = BackendException('down', isTransient: true);
      when(() => inner.readFiles(repo, 'snapshots', {'a'})).thenThrow(down);

      await expectLater(
        backend.readFiles(repo, 'snapshots', {'a'}),
        throwsA(same(down)),
      );
      verify(() => inner.readFiles(repo, 'snapshots', {'a'})).called(3);
    });

    test('fails at once on an error that will happen again', () async {
      final forbidden = BackendException('HTTP 403');
      when(
        () => inner.readFiles(repo, 'snapshots', {'a'}),
      ).thenThrow(forbidden);

      await expectLater(
        backend.readFiles(repo, 'snapshots', {'a'}),
        throwsA(same(forbidden)),
      );
      verify(() => inner.readFiles(repo, 'snapshots', {'a'})).called(1);
      expect(sleeps, isEmpty);
    });

    for (final error in [
      TimeoutException('slow'),
      const SocketException('reset'),
      http.ClientException('closed'),
    ]) {
      test('retries a ${error.runtimeType}', () async {
        var calls = 0;
        when(() => inner.readFiles(repo, 'snapshots', {'a'})).thenAnswer((_) {
          if (++calls < 2) throw error;
          return Future.value(result);
        });

        expect(await backend.readFiles(repo, 'snapshots', {'a'}), result);
        expect(calls, 2);
      });
    }

    test('names the upload when it retries one', () async {
      var calls = 0;
      when(
        () => inner.writeFiles(
          repo,
          'snapshots',
          result,
          message: any(named: 'message'),
        ),
      ).thenAnswer((_) {
        if (++calls < 2) throw BackendException('flaky', isTransient: true);
        return Future.value(1);
      });

      expect(
        await backend.writeFiles(repo, 'snapshots', result, message: 'm'),
        1,
      );
      expect(warnings.single.message, startsWith('Uploading to snapshots'));
    });

    test('retries reading a directory', () async {
      final snapshot = (commit: 'c' * 40, files: result);
      var calls = 0;
      when(() => inner.readDirectory(repo, 'HEAD', 'cases')).thenAnswer((_) {
        if (++calls < 2) throw BackendException('flaky', isTransient: true);
        return Future.value(snapshot);
      });

      expect(await backend.readDirectory(repo, 'HEAD', 'cases'), snapshot);
      expect(calls, 2);
    });
  });

  group('ExternalDataBackend.fromEnvironment', () {
    test('uses the GitHub API with GH_TOKEN', () {
      final backend = ExternalDataBackend.fromEnvironment(
        environment: {'GH_TOKEN': 't'},
        logger: Logger('test'),
      );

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
        final backend = ExternalDataBackend.fromEnvironment(
          environment: environment,
          logger: Logger('test'),
        );

        expect((backend as RetryingBackend).backend, isA<GitBackend>());
      });
    }
  });
}
