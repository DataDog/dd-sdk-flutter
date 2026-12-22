// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:typed_data';

import 'package:http/http.dart' as http;
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;
import 'package:tar/tar.dart';

final class BackendException implements Exception {
  BackendException(this.message, {this.isTransient = false});

  final String message;

  /// Whether trying again may succeed, as after a timeout or a server error.
  final bool isTransient;

  @override
  String toString() => message;
}

/// The files of a directory at a commit.
typedef Snapshot = ({String commit, Map<String, Uint8List> files});

typedef _PathFilter = bool Function(String path);

/// Reads files from a GitHub repository.
abstract interface class ExternalDataBackend {
  /// Picks the backend for this environment: the GitHub API when `GH_TOKEN`
  /// is set, as on CI, whose git mirror doesn't serve private repositories,
  /// and git with the developer's own credentials otherwise.
  factory ExternalDataBackend.fromEnvironment({
    required Logger logger,
    Map<String, String>? environment,
  }) {
    final token = (environment ?? Platform.environment)['GH_TOKEN'];
    final backend = token != null && token.isNotEmpty
        ? GitHubTarballBackend(token: token, logger: logger)
        : GitBackend(logger: logger);
    return RetryingBackend(backend, logger: logger);
  }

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

  /// Adds [files], by path, to [branch] of [repo] in one commit, skipping the
  /// paths that already hold a file, and returns how many it added.
  ///
  /// Fails if a path holds a link or a submodule.
  Future<int> writeFiles(
    String repo,
    String branch,
    Map<String, Uint8List> files, {
    required String message,
  });
}

/// Implements reading on top of [_read], which each backend provides.
abstract base class _ReadingBackend implements ExternalDataBackend {
  /// Reads the files at [ref] whose paths [wanted] accepts, with the commit
  /// [ref] resolves to.
  Future<Snapshot> _read(String repo, String ref, _PathFilter wanted);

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
      (path) => directory.isEmpty || p.posix.isWithin(directory, path),
    );
    return (
      commit: commit,
      files: {
        for (final MapEntry(key: path, value: bytes) in files.entries)
          directory.isEmpty ? path : p.posix.relative(path, from: directory):
              bytes,
      },
    );
  }
}

/// Downloads [ref]'s tarball with the GitHub API.
final class GitHubTarballBackend extends _ReadingBackend {
  GitHubTarballBackend({
    required this.token,
    http.Client? client,
    this.timeout = const Duration(minutes: 5),
    required this.logger,
  }) : _client = client ?? http.Client();

  final String token;
  final Duration timeout;

  /// Logs each request at [Level.FINE].
  final Logger logger;
  final http.Client _client;

  Map<String, String> get _headers => {
    'Authorization': 'Bearer $token',
    'X-GitHub-Api-Version': '2022-11-28',
  };

  @override
  Future<int> writeFiles(
    String repo,
    String branch,
    Map<String, Uint8List> files, {
    required String message,
  }) => throw BackendException(
    'Uploading to $repo needs git with your own credentials.',
  );

  /// Reads [ref] within [timeout], aborting its requests when it runs out.
  @override
  Future<Snapshot> _read(String repo, String ref, _PathFilter wanted) {
    final abort = Completer<void>();
    return () async {
      final commit = await _resolve(repo, ref, abort.future);
      return (
        commit: commit,
        files: await _download(repo, commit, wanted, abort.future),
      );
    }().timeout(
      timeout,
      onTimeout: () {
        abort.complete();
        throw BackendException(
          'Downloading $repo at $ref took more than ${timeout.inSeconds}s',
          isTransient: true,
        );
      },
    );
  }

  /// Whether GitHub may answer [status] differently on a retry: a server
  /// error. Its rate limits (403 and 429) last longer than the retries do.
  static bool _isTransientStatus(int status) => status >= 500;

  Future<String> _resolve(String repo, String ref, Future<void> abort) async {
    final request = http.AbortableRequest(
      'GET',
      Uri.https('api.github.com', '/repos/$repo/commits/$ref'),
      abortTrigger: abort,
    )..headers.addAll({..._headers, 'Accept': 'application/vnd.github.sha'});
    logger.fine('GET ${request.url}');
    final response = await http.Response.fromStream(
      await _client.send(request),
    );
    if (response.statusCode != 200) {
      throw BackendException(
        'Resolving $ref in $repo failed with HTTP ${response.statusCode}: '
        '${response.body.length > 200 ? response.body.substring(0, 200) : response.body}',
        isTransient: _isTransientStatus(response.statusCode),
      );
    }
    return response.body.trim();
  }

  Future<Map<String, Uint8List>> _download(
    String repo,
    String ref,
    _PathFilter wanted,
    Future<void> abort,
  ) async {
    final request = http.AbortableRequest(
      'GET',
      Uri.https('api.github.com', '/repos/$repo/tarball/$ref'),
      abortTrigger: abort,
    )..headers.addAll({..._headers, 'Accept': 'application/vnd.github+json'});
    logger.fine('GET ${request.url}');
    final response = await _client.send(request);
    if (response.statusCode != 200) {
      final body = await response.stream.bytesToString();
      throw BackendException(
        'Downloading $repo at $ref failed with HTTP ${response.statusCode}: '
        '${body.length > 200 ? body.substring(0, 200) : body}',
        isTransient: _isTransientStatus(response.statusCode),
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
final class GitBackend extends _ReadingBackend {
  GitBackend({
    String Function(String repo)? urlFor,
    this.signCommits = true,
    this.environment = const {},
    this.timeout = const Duration(minutes: 5),
    required this.logger,
  }) : _urlFor = urlFor ?? ((repo) => 'git@github.com:$repo.git');

  final String Function(String repo) _urlFor;

  /// Whether [writeFiles] signs its commit, which protected branches can
  /// require.
  final bool signCommits;

  /// Added to the environment of every git command.
  final Map<String, String> environment;
  final Duration timeout;

  /// Logs each git command at [Level.FINE].
  final Logger logger;

  /// The modes git records for files in a tree, which tell regular files
  /// from links (`120000`) and submodules (`160000`).
  static const _regularFileMode = '100644';
  static const _executableFileMode = '100755';

  /// Commits on top of [branch] without checking it out: the new blobs are
  /// added to the index read from its tree, so git downloads none of the
  /// existing files.
  @override
  Future<int> writeFiles(
    String repo,
    String branch,
    Map<String, Uint8List> files, {
    required String message,
  }) async {
    final directory = Directory.systemTemp.createTempSync('external_data_git_');
    try {
      Future<String> git(List<String> arguments, {String? stdin}) =>
          _git(directory, arguments, stdin: stdin);

      final existing = await _fetchTrees(directory, repo, branch);
      final occupied = [
        for (final path in files.keys)
          if (existing.containsKey(path) && existing[path] == null) path,
      ];
      if (occupied.isNotEmpty) {
        throw BackendException(
          '$branch of $repo holds a link or submodule at '
          '${occupied.join(', ')}, which a fetch would skip',
        );
      }
      final added = [
        for (final MapEntry(key: path, value: bytes) in files.entries)
          if (!existing.containsKey(path)) (path: path, bytes: bytes),
      ];
      if (added.isEmpty) return 0;
      final blobFiles = [
        for (final (index, file) in added.indexed)
          File(p.join(directory.path, 'blob-$index'))
            ..writeAsBytesSync(file.bytes),
      ];
      final blobs = LineSplitter.split(
        await git([
          'hash-object',
          '-w',
          '--no-filters',
          '--stdin-paths',
        ], stdin: blobFiles.map((f) => f.path).join('\n')),
      ).toList();
      await git(['read-tree', 'FETCH_HEAD']);
      await git(
        ['update-index', '--add', '--index-info'],
        stdin: [
          for (final (index, file) in added.indexed)
            '$_regularFileMode ${blobs[index]}\t${file.path}',
        ].join('\n'),
      );
      final tree = (await git(['write-tree'])).trim();
      final commit = (await git([
        'commit-tree',
        signCommits ? '-S' : '--no-gpg-sign',
        '-p',
        'FETCH_HEAD',
        '-m',
        message,
        tree,
      ])).trim();
      try {
        await git(['push', '-q', 'origin', '$commit:refs/heads/$branch']);
      } on BackendException catch (e) {
        // Another upload moved the branch, before the push or during it; a
        // retry commits on top of it.
        if (!e.message.contains('[rejected]') &&
            !e.message.contains('cannot lock ref')) {
          rethrow;
        }
        throw BackendException(
          '$branch in $repo moved during the upload: ${e.message}',
          isTransient: true,
        );
      }
      return added.length;
    } finally {
      directory.deleteSync(recursive: true);
    }
  }

  @override
  Future<Snapshot> _read(String repo, String ref, _PathFilter wanted) async {
    final directory = Directory.systemTemp.createTempSync('external_data_git_');
    try {
      Future<String> git(List<String> arguments, {String? stdin}) =>
          _git(directory, arguments, stdin: stdin);

      final trees = await _fetchTrees(directory, repo, ref);
      final blobs = {
        for (final MapEntry(key: path, value: blob) in trees.entries)
          if (blob != null && wanted(path)) path: blob,
      };
      final commit = (await git(['rev-parse', 'FETCH_HEAD^{commit}'])).trim();
      if (blobs.isEmpty) {
        return (commit: commit, files: <String, Uint8List>{});
      }
      final ids = blobs.values.toSet().join('\n');
      await git([
        '-c',
        'fetch.negotiationAlgorithm=noop',
        'fetch',
        '-q',
        '--no-tags',
        '--no-write-fetch-head',
        '--filter=blob:none',
        '--stdin',
        'origin',
      ], stdin: ids);
      final contents = (await _gitBytes(directory, [
        'cat-file',
        '--batch',
      ], stdin: ids)).catFileBlobs;
      return (
        commit: commit,
        files: {
          for (final MapEntry(key: path, value: blob) in blobs.entries)
            path: ?contents[blob],
        },
      );
    } finally {
      directory.deleteSync(recursive: true);
    }
  }

  /// Fetches [ref]'s trees, but no blobs, into a new repository in
  /// [directory], as `FETCH_HEAD`, and returns every path it holds, with the
  /// blob of each regular file, and null for links and submodules.
  Future<Map<String, String?>> _fetchTrees(
    Directory directory,
    String repo,
    String ref,
  ) async {
    Future<String> git(List<String> arguments) => _git(directory, arguments);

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
    final entries = await git(['ls-tree', '-r', '-z', 'FETCH_HEAD']);
    return {
      // `<mode> <type> <id>\t<path>`
      for (final entry in entries.split('\x00'))
        if (entry.indexOf('\t') case final tab when tab > 0)
          entry.substring(tab + 1): switch (entry
              .substring(0, tab)
              .split(' ')) {
            [(_regularFileMode || _executableFileMode), 'blob', final blob] =>
              blob,
            _ => null,
          },
    };
  }

  Future<String> _git(
    Directory directory,
    List<String> arguments, {
    String? stdin,
  }) async => utf8.decode(await _gitBytes(directory, arguments, stdin: stdin));

  Future<Uint8List> _gitBytes(
    Directory directory,
    List<String> arguments, {
    String? stdin,
  }) async {
    logger.fine('git ${arguments.join(' ')}');
    final process = await Process.start(
      'git',
      arguments,
      workingDirectory: directory.path,
      environment: {
        'GIT_TERMINAL_PROMPT': '0',
        // Git translates its messages, and transient errors are recognized by
        // their English text.
        'LC_ALL': 'C',
        ...environment,
      },
    );
    final stdout = process.stdout.fold(
      BytesBuilder(),
      (builder, chunk) => builder..add(chunk),
    );
    final stderr = process.stderr.transform(utf8.decoder).join();
    if (stdin != null) process.stdin.write(stdin);
    await process.stdin.close();
    final exitCode = await process.exitCode.timeout(
      timeout,
      onTimeout: () {
        process.kill(ProcessSignal.sigkill);
        throw BackendException(
          'git ${arguments.join(' ')} took more than ${timeout.inSeconds}s',
          isTransient: true,
        );
      },
    );
    if (exitCode != 0) {
      final error = (await stderr).trim();
      throw BackendException(
        'git ${arguments.join(' ')} failed ($exitCode): $error',
        isTransient: _connectionErrors.any(error.contains),
      );
    }
    return (await stdout).takeBytes();
  }

  /// What git prints when the connection to the remote failed, rather than
  /// the remote refusing the request.
  static const _connectionErrors = [
    'Could not resolve host',
    'Failed to connect to',
    'Connection reset',
    'Connection timed out',
    'Operation timed out',
    'The remote end hung up unexpectedly',
    'early EOF',
    'RPC failed; curl',
    'unexpected disconnect',
  ];
}

extension on Uint8List {
  /// The blobs in this output of `git cat-file --batch`, by id.
  Map<String, Uint8List> get catFileBlobs {
    final blobs = <String, Uint8List>{};
    var offset = 0;
    while (offset < length) {
      final newline = indexOf(0x0a, offset);
      final header = ascii.decode(
        sublist(offset, newline < 0 ? length : newline),
      );
      if (header.split(' ') case [
        final id,
        'blob',
        final size,
      ] when newline >= 0) {
        final start = newline + 1;
        final end = start + int.parse(size);
        blobs[id] = sublist(start, end);
        offset = end + 1;
      } else {
        throw BackendException('git cat-file returned "$header"');
      }
    }
    return blobs;
  }
}

/// Retries a backend's transient failures, such as timeouts and server errors.
final class RetryingBackend implements ExternalDataBackend {
  RetryingBackend(
    this.backend, {
    this.attempts = 3,
    this.delay = const Duration(seconds: 2),
    Future<void> Function(Duration)? sleep,
    required this.logger,
  }) : assert(attempts > 0),
       _sleep = sleep ?? Future.delayed;

  final ExternalDataBackend backend;
  final int attempts;
  final Duration delay;

  /// Logs each failed attempt that is retried as a warning.
  final Logger logger;
  final Future<void> Function(Duration) _sleep;

  @override
  Future<Map<String, Uint8List>> readFiles(
    String repo,
    String ref,
    Set<String> paths,
  ) => _retry(
    'Reading $repo at $ref',
    () => backend.readFiles(repo, ref, paths),
  );

  @override
  Future<Snapshot> readDirectory(String repo, String ref, String directory) =>
      _retry(
        'Reading $repo at $ref',
        () => backend.readDirectory(repo, ref, directory),
      );

  /// Retrying is safe: [writeFiles] skips the files a failed attempt added.
  @override
  Future<int> writeFiles(
    String repo,
    String branch,
    Map<String, Uint8List> files, {
    required String message,
  }) => _retry(
    'Uploading to $branch in $repo',
    () => backend.writeFiles(repo, branch, files, message: message),
  );

  /// Runs [action], again after [delay] when it fails in a way that
  /// [_isTransient], up to [attempts] times. Rethrows the last failure.
  Future<T> _retry<T>(String description, Future<T> Function() action) async {
    for (var attempt = 1; ; attempt++) {
      try {
        return await action();
      } on Exception catch (e) {
        if (attempt >= attempts || !_isTransient(e)) rethrow;
        logger.warning(
          '$description failed (attempt $attempt/$attempts), '
          'retrying in ${delay.inSeconds}s: $e',
        );
        await _sleep(delay);
      }
    }
  }

  /// Whether [error] may not happen again: a timeout, a dropped connection,
  /// or a failure the backend marked as transient.
  static bool _isTransient(Exception error) => switch (error) {
    BackendException(:final isTransient) => isTransient,
    TimeoutException() || SocketException() || http.ClientException() => true,
    _ => false,
  };
}
