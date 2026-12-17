// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:io';

import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import 'blob_cache.dart';
import 'lockfile.dart';

/// Files that tools add on their own, which don't make a dest stale.
const ignoredFileNames = {'.DS_Store'};

@immutable
final class VerifyResult {
  VerifyResult({
    required this.missing,
    required this.mismatched,
    required this.extra,
  });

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

/// Compares the files in [Lockfile.dest] with the lockfile, offline.
Future<VerifyResult> verifyDest(Directory root, Lockfile lockfile) async {
  final dest = Directory(p.join(root.path, lockfile.dest));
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
    } else if (await sha256OfFile(file) != hash) {
      mismatched.add(path);
    }
  }
  return VerifyResult(
    missing: missing,
    mismatched: mismatched,
    extra: extra..sort(),
  );
}

/// Returns why [Lockfile.dest] can't hold downloaded files, or null.
///
/// Fetching replaces the dest's content, so it must be git-ignored, and
/// hold no tracked file, which an ignore rule wouldn't stop git from seeing.
Future<String?> destError(Directory root, Lockfile lockfile) async {
  final dest = lockfile.dest;
  if (dest.toLowerCase().overlaps(toolDirectory.toLowerCase())) {
    return '$dest overlaps $toolDirectory, where the tool keeps its cache';
  }
  final tracked = await Process.run('git', [
    'ls-files',
    '--',
    dest,
  ], workingDirectory: root.path);
  if (tracked.exitCode != 0) {
    return 'Couldn\'t list the tracked files in $dest: ${tracked.stderr}';
  }
  if ('${tracked.stdout}'.trim().isNotEmpty) {
    return '$dest holds tracked files: remove them with `git rm --cached -r $dest`';
  }
  final ignored = await Process.run('git', [
    'check-ignore',
    '-q',
    '$dest/',
  ], workingDirectory: root.path);
  if (ignored.exitCode == 1) {
    return '$dest must be git-ignored: add it to a .gitignore';
  }
  if (ignored.exitCode != 0) {
    return 'Couldn\'t check that $dest is git-ignored: ${ignored.stderr}';
  }
  return null;
}
