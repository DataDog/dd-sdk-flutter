// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:io';

import 'package:args/command_runner.dart';

import 'backend.dart';
import 'blob_cache.dart';
import 'fetch.dart';
import 'lockfile.dart';
import 'verify.dart';

typedef BackendFactory = TestDataBackend Function();

/// Runs `test_data` with [arguments], and returns the exit code.
Future<int> runTestData(
  List<String> arguments, {
  required Directory root,
  BackendFactory backend = backendFromEnvironment,
  StringSink? out,
  StringSink? err,
}) async {
  out ??= stdout;
  err ??= stderr;
  final runner =
      CommandRunner<int>(
          'test_data',
          'Fetches and verifies the test data that test_data/*.lock.json '
              'pins outside this repository.',
        )
        ..addCommand(_FetchCommand(root, backend, out))
        ..addCommand(_VerifyCommand(root, out));
  try {
    return await runner.run(arguments) ?? 0;
  } on UsageException catch (e) {
    err.writeln(e);
    return 64;
  } on Exception catch (e) {
    err.writeln(e);
    return 1;
  }
}

abstract base class _DatasetCommand extends Command<int> {
  _DatasetCommand(this.root, this.out);

  final Directory root;
  final StringSink out;

  @override
  String get invocation => '${runner?.executableName} $name [<dataset>...]';

  /// The lockfiles named by the arguments, or all of them if there are none.
  Map<String, Lockfile> selectedLockfiles() {
    final lockfiles = readLockfiles(root);
    final names = argResults?.rest ?? const [];
    if (names.isEmpty) return lockfiles;
    final unknown = names.where((name) => !lockfiles.containsKey(name));
    if (unknown.isNotEmpty) {
      usageException(
        'Unknown dataset(s): ${unknown.join(', ')}. Known: '
        '${lockfiles.keys.isEmpty ? 'none' : lockfiles.keys.join(', ')}.',
      );
    }
    return {for (final name in names) name: ?lockfiles[name]};
  }
}

final class _FetchCommand extends _DatasetCommand {
  _FetchCommand(super.root, this._backend, super.out);

  final BackendFactory _backend;

  @override
  String get name => 'fetch';

  @override
  String get description =>
      'Copies the files of each dataset to its dest, downloading only the '
      'ones not cached in .build/test-data.';

  @override
  Future<int> run() async {
    final cache = BlobCache.inRepository(root);
    final backend = _backend();
    for (final MapEntry(key: name, value: lockfile)
        in selectedLockfiles().entries) {
      final result = await fetchDataset(
        name,
        lockfile,
        root: root,
        backend: backend,
        cache: cache,
      );
      out.writeln(result.describe(name));
    }
    return 0;
  }
}

final class _VerifyCommand extends _DatasetCommand {
  _VerifyCommand(super.root, super.out);

  @override
  String get name => 'verify';

  @override
  String get description =>
      'Checks, offline, that the dest of each dataset matches its lockfile.';

  @override
  Future<int> run() async {
    var exitCode = 0;
    for (final MapEntry(key: name, value: lockfile)
        in selectedLockfiles().entries) {
      if (await destError(root, lockfile) case final error?) {
        out.writeln('$name: $error');
        exitCode = 1;
        continue;
      }
      final result = await verifyDest(root, lockfile);
      if (result.isUpToDate) {
        out.writeln('$name: up to date');
      } else {
        out.writeln(result.describe(name));
        exitCode = 1;
      }
    }
    return exitCode;
  }
}
