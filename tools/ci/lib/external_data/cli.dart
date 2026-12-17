// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:io';

import 'package:args/command_runner.dart';

import 'backend.dart';
import 'blob_cache.dart';
import 'fetch.dart';
import 'lockfile.dart';
import 'update.dart';
import 'verify.dart';

typedef BackendFactory = ExternalDataBackend Function();

/// Uploads need write access, so they use git with the developer's own
/// credentials even when `GH_TOKEN` is set.
ExternalDataBackend _gitBackend() => RetryingBackend(GitBackend());

/// Runs `external_data` with [arguments], and returns the exit code.
Future<int> runExternalData(
  List<String> arguments, {
  required Directory root,
  BackendFactory backend = backendFromEnvironment,
  BackendFactory uploadBackend = _gitBackend,
  StringSink? out,
  StringSink? err,
}) async {
  out ??= stdout;
  err ??= stderr;
  final runner =
      CommandRunner<int>(
          'external_data',
          'Fetches, verifies, updates, and publishes the test data that '
              'external_data/*.lock.json pins outside this repository.',
        )
        ..addCommand(_FetchCommand(root, backend, out))
        ..addCommand(_VerifyCommand(root, out))
        ..addCommand(_UpdateCommand(root, backend, out))
        ..addCommand(_PublishCommand(root, uploadBackend, out));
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
      'ones not cached in .build/external-data.';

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

final class _UpdateCommand extends _DatasetCommand {
  _UpdateCommand(super.root, this._backend, super.out) {
    argParser
      ..addOption(
        'ref',
        help:
            'The upstream branch, tag, or commit to move to. Defaults to the '
            'lockfile\'s "branch", or the upstream default branch.',
      )
      ..addOption(
        'source',
        valueHelp: 'checkout',
        help:
            'For one dataset, reads a local checkout of the upstream '
            'repository instead, to try a branch that isn\'t pushed. --ref '
            'defaults to the checkout\'s HEAD.',
      );
  }

  final BackendFactory _backend;

  @override
  String get name => 'update';

  @override
  String get description =>
      'Moves each consumer dataset to the latest upstream files, and rewrites '
      'its lockfile if any changed. Prints "changed=true" or "changed=false" '
      'last.';

  @override
  Future<int> run() async {
    final source = argResults?.option('source');
    final ref = argResults?.option('ref');
    final names = argResults?.rest ?? const [];
    if (source != null && names.length != 1) {
      usageException('--source takes exactly one dataset name.');
    }
    final lockfiles = selectedLockfiles();
    final producers = [
      for (final MapEntry(key: name, value: lockfile) in lockfiles.entries)
        if (lockfile.kind == DatasetKind.producer) name,
    ];
    if (names.isNotEmpty && producers.isNotEmpty) {
      usageException(
        '${producers.join(', ')}: producers are updated with `publish`.',
      );
    }
    final cache = BlobCache.inRepository(root);
    var changed = false;
    for (final MapEntry(key: name, value: lockfile) in lockfiles.entries) {
      if (lockfile.kind != DatasetKind.consumer) continue;
      final result = await updateConsumer(
        name,
        lockfile,
        root: root,
        backend: source == null
            ? _backend()
            : GitBackend(urlFor: (_) => Directory(source).absolute.path),
        cache: cache,
        ref: ref ?? (source == null ? null : 'HEAD'),
      );
      out.writeln(result.describe(name));
      if (source != null && result.isChanged) {
        out.writeln(
          'Warning: ${result.current.commit} comes from $source. Push it to '
          '${lockfile.repo} before committing this lockfile, or nobody else '
          'can fetch it.',
        );
      }
      changed |= result.isChanged;
    }
    out.writeln('changed=$changed');
    return 0;
  }
}

final class _PublishCommand extends _DatasetCommand {
  _PublishCommand(super.root, this._backend, super.out) {
    argParser
      ..addOption(
        'from',
        valueHelp: 'dir',
        help: 'The folder of rendered files to upload. Required.',
      )
      ..addFlag(
        'remove-missing',
        negatable: false,
        help:
            'Removes the files of the lockfile that the folder doesn\'t have, '
            'instead of failing.',
      );
  }
  
  final BackendFactory _backend;

  @override
  String get name => 'publish';

  @override
  String get invocation =>
      '${runner?.executableName} $name <dataset> --from <dir>';

  @override
  String get description =>
      'Uploads the rendered files of a producer dataset that its store '
      'doesn\'t have, and rewrites its lockfile if any changed. Prints '
      '"changed=true" or "changed=false" last.';

  @override
  Future<int> run() async {
    final from = argResults?.option('from');
    if (from == null) usageException('publish needs --from <dir>.');
    if (argResults?.rest.length != 1) {
      usageException('publish takes exactly one dataset name.');
    }
    final MapEntry(key: name, value: lockfile) =
        selectedLockfiles().entries.single;
    if (lockfile.kind != DatasetKind.producer) {
      usageException('$name is a consumer: it is updated with `update`.');
    }
    final result = await publishProducer(
      name,
      lockfile,
      root: root,
      backend: _backend(),
      cache: BlobCache.inRepository(root),
      from: Directory(from),
      removeMissing: argResults?.flag('remove-missing') ?? false,
    );
    out.writeln(result.describe(name));
    out.writeln('changed=${result.isChanged}');
    return 0;
  }
}
