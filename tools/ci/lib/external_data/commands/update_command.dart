// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:io';

import 'package:collection/collection.dart';
import 'package:path/path.dart' as p;

import '../backend.dart';
import '../lockfile.dart';
import 'dataset_command.dart';

final class UpdateCommand extends DatasetCommand {
  UpdateCommand(super.root, this.reader, super.logger) {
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

  final ExternalDataBackend reader;

  @override
  String get name => 'update';

  @override
  String get description =>
      'Moves each consumer dataset to the latest upstream files, and rewrites '
      'its lockfile if any changed. Prints "changed=true" or "changed=false" '
      'last.';

  @override
  Future<int> run() async {
    final source = arguments.option('source');
    final ref = arguments.option('ref');
    final names = arguments.rest;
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
    var changed = false;
    for (final MapEntry(key: name, value: lockfile) in lockfiles.entries) {
      if (lockfile.kind != DatasetKind.consumer) continue;
      final change = await updateConsumer(
        name,
        lockfile,
        ref: ref,
        source: source,
      );
      logger.info(change.describe(name));
      if (source != null && change.isChanged) {
        logger.warning(
          'Warning: ${change.current.commit} comes from $source. Push it to '
          '${lockfile.repo} before committing this lockfile, or nobody else '
          'can fetch it.',
        );
      }
      changed |= change.isChanged;
    }
    logger.info('changed=$changed');
    return 0;
  }

  /// Moves a consumer's commit to [ref] and rewrites its lockfile, unless no
  /// file changed. Then makes its dest match, from the cache.
  ///
  /// Reads the local checkout at [source] instead of the upstream repository
  /// when set. [ref] defaults to the checkout's HEAD then, and otherwise to
  /// the lockfile's branch, or the default branch of its repository.
  Future<LockfileChange> updateConsumer(
    String name,
    Lockfile lockfile, {
    String? ref,
    String? source,
  }) async {
    final backend = source == null
        ? reader
        : GitBackend(
            urlFor: (_) => Directory(source).absolute.path,
            logger: logger,
          );
    final resolvedRef =
        ref ?? (source == null ? lockfile.branch : null) ?? 'HEAD';
    final (:commit, files: snapshot) = await backend.readDirectory(
      lockfile.repo,
      resolvedRef,
      lockfile.source ?? '',
    );
    final files = {
      for (final MapEntry(key: path, value: bytes) in snapshot.entries)
        if (!ignoredFileNames.contains(p.posix.basename(path))) path: bytes,
    };
    if (files.isEmpty) {
      throw DatasetException(
        '$name: no file under "${lockfile.source}" in ${lockfile.repo} at '
        '$resolvedRef',
      );
    }
    final hashes = await cacheFiles(files);
    final change = LockfileChange(
      previous: lockfile,
      // A commit that changes none of the files isn't worth a lockfile change.
      current:
          const MapEquality<String, String>().equals(hashes, lockfile.files)
          ? lockfile
          : lockfile.copyWith(commit: commit, files: hashes),
    );
    await applyChange(name, change, backend);
    return change;
  }
}
