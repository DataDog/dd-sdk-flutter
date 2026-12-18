// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:io';
import 'dart:typed_data';

import 'package:args/args.dart';
import 'package:args/command_runner.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import '../backend.dart';
import '../blob_cache.dart';
import '../lockfile.dart';

/// Files that tools add on their own, which don't make a dest stale.
const ignoredFileNames = {'.DS_Store'};

/// A dataset can't be fetched, updated, or published.
final class DatasetException implements Exception {
  DatasetException(this.message);

  final String message;

  @override
  String toString() => message;
}

@immutable
final class VerifyResult {
  VerifyResult({
    required List<String> missing,
    required List<String> mismatched,
    required List<String> extra,
  }) : missing = List.unmodifiable(missing),
       mismatched = List.unmodifiable(mismatched),
       extra = List.unmodifiable(extra);

  final List<String> missing;
  final List<String> mismatched;
  final List<String> extra;

  bool get isUpToDate => missing.isEmpty && mismatched.isEmpty && extra.isEmpty;

  String describe(String dataset) {
    final lines = ['$dataset is out of date:'];
    for (final (label, paths) in [
      ('missing', missing),
      ('changed', mismatched),
      ('not in the lockfile', extra),
    ]) {
      for (final path in paths) {
        lines.add('  $path ($label)');
      }
    }
    lines.add('Run `melos external_data:fetch` to update it.');
    return lines.join('\n');
  }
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

/// What `update` or `publish` changed in a lockfile.
@immutable
final class LockfileChange {
  LockfileChange({
    required this.previous,
    required this.current,
    this.uploaded = 0,
  }) : added = List.unmodifiable([
         for (final path in current.files.keys)
           if (!previous.files.containsKey(path)) path,
       ]),
       changed = List.unmodifiable([
         for (final MapEntry(key: path, value: hash) in current.files.entries)
           if (previous.files[path] case final old? when old != hash) path,
       ]),
       removed = List.unmodifiable([
         for (final path in previous.files.keys)
           if (!current.files.containsKey(path)) path,
       ]);

  final Lockfile previous;

  /// The lockfile after the change, which is [previous] if no file changed.
  final Lockfile current;

  /// The files a producer's publish added to its store.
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

/// A command over the datasets that `external_data/*.lock.json` pins, which
/// share the cache in [root] and the way their dests are checked and filled.
abstract base class DatasetCommand extends Command<int> {
  DatasetCommand(this.root, this.logger) : cache = BlobCache.inRepository(root);

  final Directory root;
  final Logger logger;
  final BlobCache cache;

  /// The parsed arguments, which the runner sets before calling [run].
  ArgResults get arguments => switch (argResults) {
    final results? => results,
    null => throw StateError('$name ran without parsed arguments'),
  };

  @override
  String get invocation => '${runner?.executableName} $name [<dataset>...]';

  /// The lockfiles named by the arguments, or all of them if there are none.
  Map<String, Lockfile> selectedLockfiles() {
    final lockfiles = Lockfile.readAll(root);
    final names = arguments.rest;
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

  /// Returns why [Lockfile.dest] can't hold downloaded files, or null.
  ///
  /// Fetching replaces the dest's content, so it must be git-ignored, and
  /// hold no tracked file, which an ignore rule wouldn't stop git from seeing.
  ///
  /// It runs git without a shell, unlike `GitDir.runCommand`, so that on
  /// Windows the dest reaches git as one argument that `cmd.exe` can't
  /// interpret.
  Future<String?> destError(Lockfile lockfile) async {
    final dest = lockfile.dest;
    final toolFolder = Directory(p.join(root.path, toolDirectory));
    if (lockfile.destIn(root).overlaps(toolFolder)) {
      return '$dest overlaps $toolDirectory, where the tool keeps its cache';
    }
    Future<ProcessResult> git(List<String> arguments) =>
        Process.run('git', arguments, workingDirectory: root.path);
    final tracked = await git(['ls-files', '--', dest]);
    if (tracked.exitCode != 0) {
      return 'Couldn\'t list the tracked files in $dest: ${tracked.stderr}';
    }
    if ('${tracked.stdout}'.trim().isNotEmpty) {
      return '$dest holds tracked files: remove them with `git rm --cached -r $dest`';
    }
    final ignored = await git(['check-ignore', '-q', '$dest/']);
    if (ignored.exitCode == 1) {
      return '$dest must be git-ignored: add it to a .gitignore';
    }
    if (ignored.exitCode != 0) {
      return 'Couldn\'t check that $dest is git-ignored: ${ignored.stderr}';
    }
    return null;
  }

  /// Compares the files in [Lockfile.dest] with the lockfile, offline.
  Future<VerifyResult> verifyDest(Lockfile lockfile) async {
    final dest = lockfile.destIn(root);
    final found = <String, File>{};
    final extra = <String>[];
    if (dest.existsSync()) {
      for (final entity in dest.listSync(recursive: true, followLinks: false)) {
        if (entity is Directory) continue;
        if (ignoredFileNames.contains(p.basename(entity.path))) continue;
        final path = p.posix.joinAll(
          p.split(p.relative(entity.path, from: dest.path)),
        );
        if (entity is File && lockfile.files.containsKey(path)) {
          found[path] = entity;
        } else {
          extra.add(path);
        }
      }
    }
    final missing = <String>[];
    final mismatched = <String>[];
    for (final MapEntry(key: path, value: hash) in lockfile.files.entries) {
      final file = found[path];
      if (file == null) {
        missing.add(path);
      } else if (await BlobCache.sha256OfFile(file) != hash) {
        mismatched.add(path);
      }
    }
    return VerifyResult(
      missing: missing,
      mismatched: mismatched,
      extra: extra..sort(),
    );
  }

  /// Makes [Lockfile.dest] match the lockfile.
  ///
  /// Reads [backend] only for files missing from the cache, and not at all
  /// when the dest is already up to date.
  Future<FetchResult> fetchDataset(
    String name,
    Lockfile lockfile,
    ExternalDataBackend backend,
  ) async {
    if (await destError(lockfile) case final error?) {
      throw DatasetException('$name: $error');
    }
    final before = await verifyDest(lockfile);
    if (before.isUpToDate) {
      return const FetchResult(downloaded: 0, copied: 0, removed: 0);
    }

    final stale = {...before.missing, ...before.mismatched};
    final downloaded = await _download(name, lockfile, stale, backend);

    final dest = lockfile.destIn(root).path;
    String local(String path) => p.joinAll([dest, ...p.posix.split(path)]);
    for (final path in before.extra) {
      final file = local(path);
      if (FileSystemEntity.isLinkSync(file)) {
        Link(file).deleteSync();
      } else {
        File(file).deleteSync();
      }
      _deleteEmptyParents(file, dest);
    }
    for (final path in stale) {
      if (lockfile.files[path] case final hash?) {
        final target = local(path);
        if (FileSystemEntity.isDirectorySync(target)) {
          Directory(target).deleteSync(recursive: true);
        }
        final file = File(target);
        await cache.copyTo(hash, file);

        if (await BlobCache.sha256OfFile(file) != hash) {
          throw DatasetException(
            '$name: the cached copy of $path is corrupted. Delete '
            '$toolDirectory and fetch again.',
          );
        }
      }
    }

    return FetchResult(
      downloaded: downloaded,
      copied: stale.length,
      removed: before.extra.length,
    );
  }

  /// Stores [files] in the cache, and returns their sha256 by path.
  @protected
  Future<Map<String, String>> cacheFiles(Map<String, Uint8List> files) async {
    final hashes = <String, String>{};
    for (final MapEntry(key: path, value: bytes) in files.entries) {
      hashes[path] = await cache.put(bytes);
    }
    return hashes;
  }

  /// Makes the dest match [change]'s lockfile, from the cache, then writes
  /// the lockfile if it changed, so that a failed command can be run again.
  @protected
  Future<void> applyChange(
    String name,
    LockfileChange change,
    ExternalDataBackend backend,
  ) async {
    if (change.current.validate() case final error?) {
      throw DatasetException('$name: $error');
    }
    await fetchDataset(name, change.current, backend);
    if (change.isChanged) change.current.write(Lockfile.fileOf(root, name));
  }

  /// Deletes the folders above [file] that hold nothing but
  /// [ignoredFileNames], up to [dest].
  ///
  /// A leftover folder would keep its old spelling on the default macOS and
  /// Windows disks, so a file renamed from `cases/a.json` to `Cases/a.json`
  /// would be copied back under `cases`.
  static void _deleteEmptyParents(String file, String dest) {
    for (
      var dir = Directory(p.dirname(file));
      p.isWithin(dest, dir.path);
      dir = dir.parent
    ) {
      final entries = dir.listSync(followLinks: false);
      if (entries.any(
        (entity) =>
            entity is! File ||
            !ignoredFileNames.contains(p.basename(entity.path)),
      )) {
        break;
      }
      for (final entry in entries) {
        entry.deleteSync();
      }
      dir.deleteSync();
    }
  }

  /// Downloads the files at [paths] that the cache lacks, and returns how
  /// many were read.
  Future<int> _download(
    String name,
    Lockfile lockfile,
    Set<String> paths,
    ExternalDataBackend backend,
  ) async {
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
        throw DatasetException(switch (lockfile.kind) {
          DatasetKind.consumer =>
            '$name: $remotePath isn\'t in $at. If it moved upstream, run '
                '`melos external_data:update -- $name`.',
          DatasetKind.producer =>
            '$name: $path ($hash) was never uploaded to $at. Whoever changed '
                'it must run `melos external_data:publish -- $name --from <dir>`.',
        });
      }
      try {
        await cache.put(bytes, expected: hash);
      } on BlobHashMismatch catch (e) {
        throw DatasetException(
          '$name: $remotePath in $at doesn\'t match the lockfile ($e).',
        );
      }
    }
    return missing.length;
  }
}
