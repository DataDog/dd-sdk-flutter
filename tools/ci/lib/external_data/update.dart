// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:io';
import 'dart:typed_data';

import 'package:collection/collection.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import 'backend.dart';
import 'blob_cache.dart';
import 'fetch.dart';
import 'lockfile.dart';
import 'verify.dart';

final class UpdateException implements Exception {
  UpdateException(this.message);

  final String message;

  @override
  String toString() => message;
}

@immutable
final class UpdateResult {
  UpdateResult({
    required this.previous,
    required this.current,
    this.uploaded = 0,
  }) : added = [
         for (final path in current.files.keys)
           if (!previous.files.containsKey(path)) path,
       ],
       changed = [
         for (final MapEntry(key: path, value: hash) in current.files.entries)
           if (previous.files[path] case final old? when old != hash) path,
       ],
       removed = [
         for (final path in previous.files.keys)
           if (!current.files.containsKey(path)) path,
       ];

  final Lockfile previous;

  /// The lockfile after the update, which is [previous] if no file changed.
  final Lockfile current;

  /// The files a producer update added to its store.
  final int uploaded;
  final List<String> added;
  final List<String> changed;
  final List<String> removed;

  bool get isChanged =>
      added.isNotEmpty || changed.isNotEmpty || removed.isNotEmpty;

  String describe(String dataset) {
    String short(String? commit) => commit?.substring(0, 7) ?? '';
    if (!isChanged) {
      return switch (current.commit) {
        final commit? => '$dataset: up to date at ${short(commit)}',
        null => '$dataset: up to date',
      };
    }
    final lines = [
      switch (current.kind) {
        DatasetKind.consumer =>
          '$dataset: ${short(previous.commit)} -> ${short(current.commit)}',
        DatasetKind.producer =>
          '$dataset: uploaded $uploaded new file(s) to ${current.repo}',
      },
      for (final (label, paths) in [
        ('added', added),
        ('changed', changed),
        ('removed', removed),
      ])
        for (final path in paths) '  $path ($label)',
    ];
    return lines.join('\n');
  }
}

/// Moves a consumer's commit to [ref] and rewrites its lockfile, unless no
/// file changed. Then makes its dest match, from the cache.
///
/// [ref] defaults to the lockfile's branch, or the default branch of its
/// repository.
Future<UpdateResult> updateConsumer(
  String name,
  Lockfile lockfile, {
  required Directory root,
  required ExternalDataBackend backend,
  required BlobCache cache,
  String? ref,
}) async {
  if (lockfile.kind != DatasetKind.consumer) {
    throw UpdateException('$name is a producer: update it with --from <dir>');
  }
  final resolvedRef = ref ?? lockfile.branch ?? 'HEAD';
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
    throw UpdateException(
      '$name: no file under "${lockfile.source}" in ${lockfile.repo} at '
      '$resolvedRef',
    );
  }
  final hashes = await _cache(files, cache);
  final result = UpdateResult(
    previous: lockfile,
    // A commit that changes none of the files isn't worth a lockfile change.
    current: const MapEquality<String, String>().equals(hashes, lockfile.files)
        ? lockfile
        : lockfile.copyWith(commit: commit, files: hashes),
  );
  await _apply(name, result, root: root, backend: backend, cache: cache);
  return result;
}

/// Uploads the files of [from] that a producer's store doesn't have, and
/// rewrites its lockfile to them, unless no file changed. Then makes its dest
/// match, from the cache.
///
/// Fails if a file of the lockfile is missing from [from], unless
/// [removeMissing], so that rendering only some files doesn't remove the
/// others.
Future<UpdateResult> updateProducer(
  String name,
  Lockfile lockfile, {
  required Directory root,
  required ExternalDataBackend backend,
  required BlobCache cache,
  required Directory from,
  bool removeMissing = false,
}) async {
  if (lockfile.kind != DatasetKind.producer) {
    throw UpdateException('$name is a consumer: update it without --from');
  }
  // Checked before uploading, so the store gets no file that can't be used.
  if (await destError(root, lockfile) case final error?) {
    throw UpdateException('$name: $error');
  }
  if (!from.existsSync()) {
    throw UpdateException('${from.path} doesn\'t exist');
  }
  final files = {
    for (final entity in from.listSync(recursive: true, followLinks: false))
      if (entity is File && !ignoredFileNames.contains(p.basename(entity.path)))
        p.posix.joinAll(p.split(p.relative(entity.path, from: from.path))):
            entity.readAsBytesSync(),
  };
  if (files.isEmpty) throw UpdateException('${from.path} has no file');
  final missing = [
    for (final path in lockfile.files.keys)
      if (!files.containsKey(path)) path,
  ];
  if (missing.isNotEmpty && !removeMissing) {
    throw UpdateException(
      '$name: ${from.path} is missing ${missing.length} file(s) of the '
      'lockfile: ${missing.take(5).join(', ')}'
      '${missing.length > 5 ? ', ...' : ''}. Render all of them, or pass '
      '--remove-missing to remove them.',
    );
  }

  final hashes = await _cache(files, cache);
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
  final result = UpdateResult(
    previous: lockfile,
    current: current,
    uploaded: uploaded,
  );
  await _apply(name, result, root: root, backend: backend, cache: cache);
  return result;
}

/// Stores [files] in [cache], and returns their sha256 by path.
Future<Map<String, String>> _cache(
  Map<String, Uint8List> files,
  BlobCache cache,
) async {
  final hashes = <String, String>{};
  for (final MapEntry(key: path, value: bytes) in files.entries) {
    final hash = sha256OfBytes(bytes);
    await cache.put(hash, bytes);
    hashes[path] = hash;
  }
  return hashes;
}

/// Makes the dest match [result]'s lockfile, from the cache, then writes the
/// lockfile if it changed, so that a failed update can be run again.
Future<void> _apply(
  String name,
  UpdateResult result, {
  required Directory root,
  required ExternalDataBackend backend,
  required BlobCache cache,
}) async {
  await fetchDataset(
    name,
    result.current,
    root: root,
    backend: backend,
    cache: cache,
  );
  if (result.isChanged) result.current.write(lockfileOf(root, name));
}
