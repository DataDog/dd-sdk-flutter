// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import 'backend.dart';
import 'blob_cache.dart';
import 'lockfile.dart';
import 'verify.dart';

final class FetchException implements Exception {
  FetchException(this.message);

  final String message;

  @override
  String toString() => message;
}

@immutable
final class FetchResult {
  const FetchResult({
    required this.downloaded,
    required this.copied,
    required this.removed,
  });

  /// Files read from the remote, the others coming from the cache.
  final int downloaded;
  final int copied;
  final int removed;

  bool get changed => copied > 0 || removed > 0;

  String describe(String dataset) => changed
      ? '$dataset: copied $copied file(s) ($downloaded downloaded), '
            'removed $removed'
      : '$dataset: up to date';
}

/// Makes [Lockfile.dest] match the lockfile.
///
/// Reads the network only for files missing from [cache], and not at all
/// when the dest is already up to date.
Future<FetchResult> fetchDataset(
  String name,
  Lockfile lockfile, {
  required Directory root,
  required ExternalDataBackend backend,
  required BlobCache cache,
}) async {
  if (await destError(root, lockfile) case final error?) {
    throw FetchException('$name: $error');
  }
  final before = await verifyDest(root, lockfile);
  if (before.isUpToDate) {
    return const FetchResult(downloaded: 0, copied: 0, removed: 0);
  }

  final stale = {...before.missing, ...before.mismatched};
  final downloaded = await _download(
    name,
    lockfile,
    stale,
    backend: backend,
    cache: cache,
  );

  final dest = p.join(root.path, lockfile.dest);
  String local(String path) => p.joinAll([dest, ...p.posix.split(path)]);
  for (final path in before.extra) {
    final file = local(path);
    if (FileSystemEntity.isLinkSync(file)) {
      Link(file).deleteSync();
    } else {
      File(file).deleteSync();
    }
  }
  for (final path in stale) {
    if (lockfile.files[path] case final hash?) {
      final target = local(path);
      if (FileSystemEntity.isDirectorySync(target)) {
        Directory(target).deleteSync(recursive: true);
      }
      await cache.copyTo(hash, File(target));
    }
  }

  final after = await verifyDest(root, lockfile);
  if (!after.isUpToDate) throw FetchException(after.describe(name));
  return FetchResult(
    downloaded: downloaded,
    copied: stale.length,
    removed: before.extra.length,
  );
}

/// Downloads the files at [paths] that [cache] lacks, and returns how many
/// were read.
Future<int> _download(
  String name,
  Lockfile lockfile,
  Set<String> paths, {
  required ExternalDataBackend backend,
  required BlobCache cache,
}) async {
  final missing = {
    for (final path in paths)
      if (lockfile.files[path] case final hash? when !cache.contains(hash))
        path: hash,
  };
  if (missing.isEmpty) return 0;
  final remotePaths = {
    for (final path in missing.keys) path: lockfile.remotePath(path),
  };
  final read = await backend.readFiles(
    lockfile.repo,
    lockfile.ref,
    remotePaths.values.toSet(),
  );
  final at = '${lockfile.repo} at ${lockfile.ref}';
  for (final MapEntry(key: path, value: hash) in missing.entries) {
    final remotePath = remotePaths[path];
    final bytes = read[remotePath];
    if (bytes == null) {
      throw FetchException(switch (lockfile.kind) {
        DatasetKind.consumer =>
          '$name: $remotePath isn\'t in $at. If it moved upstream, run '
              '`melos external_data:update -- $name`.',
        DatasetKind.producer =>
          '$name: $path ($hash) was never uploaded to $at. Whoever changed '
              'it must run `melos external_data:publish -- $name --from <dir>`.',
      });
    }
    try {
      await cache.put(hash, bytes);
    } on BlobHashMismatch catch (e) {
      throw FetchException(
        '$name: $remotePath in $at doesn\'t match the lockfile ($e).',
      );
    }
  }
  return missing.length;
}
