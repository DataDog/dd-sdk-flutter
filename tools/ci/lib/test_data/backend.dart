// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:path/path.dart' as p;
import 'package:tar/tar.dart';

final class BackendException implements Exception {
  BackendException(this.message);

  final String message;

  @override
  String toString() => message;
}

/// The files of a directory at a commit.
typedef Snapshot = ({String commit, Map<String, Uint8List> files});

typedef _PathFilter = bool Function(String path);

/// Reads files from a GitHub repository.
abstract interface class TestDataBackend {
  /// Reads [paths] of [repo] (`owner/name`) at [ref], a commit or branch.
  ///
  /// Paths that don't exist at [ref] are left out of the result.
  Future<Map<String, Uint8List>> readFiles(
    String repo,
    String ref,
    Set<String> paths,
  );

  /// Reads every file under [directory] of [repo] at [ref], by its path
  /// relative to [directory], with the commit [ref] points to.
  Future<Snapshot> readDirectory(String repo, String ref, String directory);
}

/// Picks the backend for this environment: the GitHub API when `GH_TOKEN` is
/// set, as on CI, whose git mirror doesn't serve private repositories, and
/// git with the developer's own credentials otherwise.
TestDataBackend backendFromEnvironment({Map<String, String>? environment}) {
  final token = (environment ?? Platform.environment)['GH_TOKEN'];
  final backend = token != null && token.isNotEmpty
      ? GitHubTarballBackend(token: token)
      : GitBackend();
  return RetryingBackend(backend);
}

extension on String {
  /// This path relative to [directory], or null if it isn't under it.
  String? relativeTo(String directory) => directory.isEmpty
      ? this
      : startsWith('$directory/')
      ? substring(directory.length + 1)
      : null;
}

/// Downloads [ref]'s tarball with the GitHub API.
final class GitHubTarballBackend implements TestDataBackend {
  GitHubTarballBackend({
    required this.token,
    http.Client? client,
    this.timeout = const Duration(minutes: 5),
  }) : _client = client ?? http.Client();

  final String token;
  final Duration timeout;
  final http.Client _client;

  Map<String, String> get _headers => {
    'Authorization': 'Bearer $token',
    'X-GitHub-Api-Version': '2022-11-28',
  };

  @override
  Future<Map<String, Uint8List>> readFiles(
    String repo,
    String ref,
    Set<String> paths,
  ) async => (await _read(repo, ref, paths.contains)).files;

  @override
  Future<Snapshot> readDirectory(
    String repo,
    String ref,
    String directory,
  ) async {
    final (:commit, :files) = await _read(
      repo,
      ref,
      (path) => path.relativeTo(directory) != null,
    );
    return (
      commit: commit,
      files: {
        for (final MapEntry(key: path, value: bytes) in files.entries)
          ?path.relativeTo(directory): bytes,
      },
    );
  }

  Future<Snapshot> _read(String repo, String ref, _PathFilter wanted) =>
      _withTimeout(repo, ref, () async {
        final commit = await _resolve(repo, ref);
        return (commit: commit, files: await _download(repo, commit, wanted));
      }());

  Future<T> _withTimeout<T>(String repo, String ref, Future<T> future) =>
      future.timeout(
        timeout,
        onTimeout: () => throw BackendException(
          'Downloading $repo at $ref took more than ${timeout.inSeconds}s',
        ),
      );

  Future<String> _resolve(String repo, String ref) async {
    final response = await _client.get(
      Uri.https('api.github.com', '/repos/$repo/commits/$ref'),
      headers: {..._headers, 'Accept': 'application/vnd.github.sha'},
    );
    if (response.statusCode != 200) {
      throw BackendException(
        'Resolving $ref in $repo failed with HTTP ${response.statusCode}: '
        '${response.body.length > 200 ? response.body.substring(0, 200) : response.body}',
      );
    }
    return response.body.trim();
  }

  Future<Map<String, Uint8List>> _download(
    String repo,
    String ref,
    _PathFilter wanted,
  ) async {
    final request = http.Request(
      'GET',
      Uri.https('api.github.com', '/repos/$repo/tarball/$ref'),
    )..headers.addAll({..._headers, 'Accept': 'application/vnd.github+json'});
    final response = await _client.send(request);
    if (response.statusCode != 200) {
      final body = await response.stream.bytesToString();
      throw BackendException(
        'Downloading $repo at $ref failed with HTTP ${response.statusCode}: '
        '${body.length > 200 ? body.substring(0, 200) : body}',
      );
    }
    final files = <String, Uint8List>{};
    final reader = TarReader(response.stream.transform(gzip.decoder));
    try {
      while (await reader.moveNext()) {
        final entry = reader.current;
        if (entry.type != TypeFlag.reg && entry.type != TypeFlag.regA) {
          continue;
        }
        // Entries are under `<owner>-<name>-<short sha>/`.
        final separator = entry.name.indexOf('/');
        if (separator < 0) continue;
        final path = entry.name.substring(separator + 1);
        if (!wanted(path)) continue;
        final builder = BytesBuilder();
        await entry.contents.forEach(builder.add);
        files[path] = builder.takeBytes();
      }
    } finally {
      await reader.cancel();
    }
    return files;
  }
}

/// Fetches with the git CLI, so it uses the developer's SSH keys or
/// credential helper.
final class GitBackend implements TestDataBackend {
  GitBackend({
    String Function(String repo)? urlFor,
    this.timeout = const Duration(minutes: 5),
  }) : _urlFor = urlFor ?? ((repo) => 'git@github.com:$repo.git');

  final String Function(String repo) _urlFor;
  final Duration timeout;

  @override
  Future<Map<String, Uint8List>> readFiles(
    String repo,
    String ref,
    Set<String> paths,
  ) async => (await _read(repo, ref, paths.contains)).files;

  @override
  Future<Snapshot> readDirectory(
    String repo,
    String ref,
    String directory,
  ) async {
    final (:commit, :files) = await _read(
      repo,
      ref,
      (path) => path.relativeTo(directory) != null,
    );
    return (
      commit: commit,
      files: {
        for (final MapEntry(key: path, value: bytes) in files.entries)
          ?path.relativeTo(directory): bytes,
      },
    );
  }

  Future<Snapshot> _read(String repo, String ref, _PathFilter wanted) async {
    final directory = Directory.systemTemp.createTempSync('test_data_git_');
    try {
      Future<String> git(List<String> arguments, {String? stdin}) =>
          _git(directory, arguments, stdin: stdin);

      await git(['init', '-q']);
      await git(['remote', 'add', 'origin', _urlFor(repo)]);
      await git([
        'fetch',
        '-q',
        '--depth=1',
        '--filter=blob:none',
        'origin',
        ref,
      ]);
      final commit = (await git(['rev-parse', 'FETCH_HEAD'])).trim();
      final existing =
          (await git(['ls-tree', '-r', '-z', '--name-only', 'FETCH_HEAD']))
              .split('\x00')
              .where((path) => path.isNotEmpty && wanted(path))
              .toList();
      if (existing.isEmpty) {
        return (commit: commit, files: <String, Uint8List>{});
      }
      await git([
        '--literal-pathspecs',
        'checkout',
        'FETCH_HEAD',
        '--pathspec-from-file=-',
        '--pathspec-file-nul',
      ], stdin: existing.join('\x00'));
      return (
        commit: commit,
        files: {
          for (final path in existing)
            path: File(
              p.joinAll([directory.path, ...p.posix.split(path)]),
            ).readAsBytesSync(),
        },
      );
    } finally {
      directory.deleteSync(recursive: true);
    }
  }

  Future<String> _git(
    Directory directory,
    List<String> arguments, {
    String? stdin,
  }) async {
    final process = await Process.start(
      'git',
      arguments,
      workingDirectory: directory.path,
      environment: {'GIT_TERMINAL_PROMPT': '0'},
    );
    final stdout = process.stdout.transform(utf8.decoder).join();
    final stderr = process.stderr.transform(utf8.decoder).join();
    if (stdin != null) process.stdin.write(stdin);
    await process.stdin.close();
    final exitCode = await process.exitCode.timeout(
      timeout,
      onTimeout: () {
        process.kill(ProcessSignal.sigkill);
        throw BackendException(
          'git ${arguments.join(' ')} took more than ${timeout.inSeconds}s',
        );
      },
    );
    if (exitCode != 0) {
      throw BackendException(
        'git ${arguments.join(' ')} failed ($exitCode): ${(await stderr).trim()}',
      );
    }
    return stdout;
  }
}

/// Retries a backend's failures, which are usually network hiccups.
final class RetryingBackend implements TestDataBackend {
  RetryingBackend(
    this.backend, {
    this.attempts = 3,
    this.delay = const Duration(seconds: 2),
    Future<void> Function(Duration)? sleep,
  }) : assert(attempts > 0),
       _sleep = sleep ?? Future.delayed;

  final TestDataBackend backend;
  final int attempts;
  final Duration delay;
  final Future<void> Function(Duration) _sleep;

  @override
  Future<Map<String, Uint8List>> readFiles(
    String repo,
    String ref,
    Set<String> paths,
  ) => _retry(repo, ref, () => backend.readFiles(repo, ref, paths));

  @override
  Future<Snapshot> readDirectory(String repo, String ref, String directory) =>
      _retry(repo, ref, () => backend.readDirectory(repo, ref, directory));

  Future<T> _retry<T>(
    String repo,
    String ref,
    Future<T> Function() read,
  ) async {
    Exception? error;
    for (var attempt = 1; attempt <= attempts; attempt++) {
      try {
        return await read();
      } on Exception catch (e) {
        error = e;
        if (attempt < attempts) {
          stderr.writeln(
            'Reading $repo at $ref failed (attempt $attempt/$attempts), '
            'retrying in ${delay.inSeconds}s: $e',
          );
          await _sleep(delay);
        }
      }
    }
    throw BackendException(
      'Couldn\'t read $repo at $ref after $attempts attempts: $error',
    );
  }
}
