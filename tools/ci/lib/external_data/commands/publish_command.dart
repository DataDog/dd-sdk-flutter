// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:io';

import 'package:collection/collection.dart';
import 'package:path/path.dart' as p;

import '../backend.dart';
import '../lockfile.dart';
import 'dataset_command.dart';

final class PublishCommand extends DatasetCommand {
  PublishCommand(super.root, this._backend, super.out) {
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

  /// Uploads need write access, so this is git with the developer's own
  /// credentials even when `GH_TOKEN` is set.
  final ExternalDataBackend Function() _backend;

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
    final change = await publishProducer(
      name,
      lockfile,
      _backend(),
      from: Directory(from),
      removeMissing: argResults?.flag('remove-missing') ?? false,
    );
    out.writeln(change.describe(name));
    out.writeln('changed=${change.isChanged}');
    return 0;
  }

  /// Uploads the files of [from] that a producer's store doesn't have, and
  /// rewrites its lockfile to them, unless no file changed. Then makes its
  /// dest match, from the cache.
  ///
  /// Fails if a file of the lockfile is missing from [from], unless
  /// [removeMissing], so that rendering only some files doesn't remove the
  /// others.
  Future<LockfileChange> publishProducer(
    String name,
    Lockfile lockfile,
    ExternalDataBackend backend, {
    required Directory from,
    bool removeMissing = false,
  }) async {
    // Checked before uploading, so the store gets no file that can't be used.
    if (await destError(lockfile) case final error?) {
      throw DatasetException('$name: $error');
    }
    if (!from.existsSync()) {
      throw DatasetException('${from.path} doesn\'t exist');
    }
    final files = {
      for (final entity in from.listSync(recursive: true, followLinks: false))
        if (entity is File &&
            !ignoredFileNames.contains(p.basename(entity.path)))
          p.posix.joinAll(p.split(p.relative(entity.path, from: from.path))):
              entity.readAsBytesSync(),
    };
    if (files.isEmpty) throw DatasetException('${from.path} has no file');
    final missing = [
      for (final path in lockfile.files.keys)
        if (!files.containsKey(path)) path,
    ];
    if (missing.isNotEmpty && !removeMissing) {
      throw DatasetException(
        '$name: ${from.path} is missing ${missing.length} file(s) of the '
        'lockfile: ${missing.take(5).join(', ')}'
        '${missing.length > 5 ? ', ...' : ''}. Render all of them, or pass '
        '--remove-missing to remove them.',
      );
    }

    final hashes = await cacheFiles(files);
    final unchanged = const MapEquality<String, String>().equals(
      hashes,
      lockfile.files,
    );
    final current = unchanged ? lockfile : lockfile.copyWith(files: hashes);
    // Uploaded before the lockfile is written, so it never references a file
    // the store doesn't have.
    final uploaded = unchanged
        ? 0
        : await backend.writeFiles(lockfile.repo, current.ref, {
            for (final MapEntry(key: path, value: bytes) in files.entries)
              if (lockfile.files[path] != hashes[path])
                current.remotePath(path): bytes,
          }, message: 'Add files of $name');
    final change = LockfileChange(
      previous: lockfile,
      current: current,
      uploaded: uploaded,
    );
    await applyChange(name, change, backend);
    return change;
  }
}
