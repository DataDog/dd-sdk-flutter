// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:io';

import 'package:meta/meta.dart';

import 'backend.dart';
import 'blob_cache.dart';
import 'fetch.dart';
import 'lockfile.dart';

final class UpdateException implements Exception {
  UpdateException(this.message);

  final String message;

  @override
  String toString() => message;
}

@immutable
final class UpdateResult {
  const UpdateResult({
    required this.previous,
    required this.current,
    required this.added,
    required this.changed,
    required this.removed,
  });

  final Lockfile previous;

  /// The lockfile after the update, which is [previous] if no file changed.
  final Lockfile current;
  final List<String> added;
  final List<String> changed;
  final List<String> removed;

  bool get isChanged =>
      added.isNotEmpty || changed.isNotEmpty || removed.isNotEmpty;

  String describe(String dataset) {
    String short(String? commit) =>
        commit == null ? '?' : commit.substring(0, 7);
    if (!isChanged) return '$dataset: up to date at ${short(current.commit)}';
    final lines = [
      '$dataset: ${short(previous.commit)} -> ${short(current.commit)}',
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
  required TestDataBackend backend,
  required BlobCache cache,
  String? ref,
}) async {
  if (lockfile.kind != DatasetKind.consumer) {
    throw UpdateException(
      '$name is a producer, which update doesn\'t support yet',
    );
  }
  final resolvedRef = ref ?? lockfile.branch ?? 'HEAD';
  final (:commit, :files) = await backend.readDirectory(
    lockfile.repo,
    resolvedRef,
    lockfile.source ?? '',
  );
  if (files.isEmpty) {
    throw UpdateException(
      '$name: no file under "${lockfile.source}" in ${lockfile.repo} at '
      '$resolvedRef',
    );
  }
  final hashes = <String, String>{};
  for (final MapEntry(key: path, value: bytes) in files.entries) {
    final hash = sha256OfBytes(bytes);
    await cache.put(hash, bytes);
    hashes[path] = hash;
  }

  final previous = lockfile.files;
  final added = [
    for (final path in hashes.keys)
      if (!previous.containsKey(path)) path,
  ]..sort();
  final changed = [
    for (final MapEntry(key: path, value: hash) in hashes.entries)
      if (previous[path] case final old? when old != hash) path,
  ]..sort();
  final removed = [
    for (final path in previous.keys)
      if (!hashes.containsKey(path)) path,
  ];
  final isChanged =
      added.isNotEmpty || changed.isNotEmpty || removed.isNotEmpty;
  final result = UpdateResult(
    previous: lockfile,
    current: isChanged
        ? lockfile.copyWith(commit: commit, files: hashes)
        : lockfile,
    added: added,
    changed: changed,
    removed: removed,
  );
  if (!isChanged) return result;
  result.current.write(lockfileOf(root, name));
  await fetchDataset(
    name,
    result.current,
    root: root,
    backend: backend,
    cache: cache,
  );
  return result;
}
