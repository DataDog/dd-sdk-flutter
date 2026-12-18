// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:collection';
import 'dart:convert';
import 'dart:io';

import 'package:json_annotation/json_annotation.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

part 'lockfile.g.dart';

const lockfilesDirectory = 'external_data';
const lockfileExtension = '.lock.json';

@JsonEnum()
enum DatasetKind { consumer, producer }

final class LockfileException implements Exception {
  LockfileException(this.path, this.message);

  final String? path;
  final String message;

  @override
  String toString() => path == null
      ? 'Invalid lockfile: $message'
      : 'Invalid lockfile $path: $message';
}

/// A dataset of test files stored outside this repository.
///
/// Each file is downloaded to [dest], which must be git-ignored, and checked
/// against its sha256 in [files]. Committing [files] makes PR diffs show
/// which files changed, and lets `external_data verify` run offline.
@immutable
@JsonSerializable(
  checked: true,
  disallowUnrecognizedKeys: true,
  includeIfNull: false,
)
final class Lockfile {
  Lockfile({
    required this.repo,
    required this.kind,
    this.branch,
    this.commit,
    this.source,
    this.prefix,
    required this.dest,
    required Map<String, String> files,
  }) : files = Map.unmodifiable(SplayTreeMap.of(files));

  factory Lockfile.fromJson(Map<String, dynamic> json) =>
      _$LockfileFromJson(json);

  /// Parses and validates a lockfile.
  ///
  /// Throws a [LockfileException], which names the file at [path], if
  /// [source] isn't a valid lockfile.
  factory Lockfile.parse(String source, {String? path}) {
    final Object? json;
    try {
      json = jsonDecode(source);
    } on FormatException catch (e) {
      throw LockfileException(path, 'not valid JSON: ${e.message}');
    }
    if (json is! Map<String, dynamic>) {
      throw LockfileException(path, 'expected a JSON object');
    }
    final Lockfile lockfile;
    try {
      lockfile = Lockfile.fromJson(json);
    } on CheckedFromJsonException catch (e) {
      throw LockfileException(path, switch (e.key) {
        final key? => '"$key": ${e.message}',
        null => '${e.message}',
      });
    }
    if (lockfile.validate() case final error?) {
      throw LockfileException(path, error);
    }
    return lockfile;
  }

  /// Reads and validates the lockfile at [file].
  factory Lockfile.read(File file) =>
      Lockfile.parse(file.readAsStringSync(), path: file.path);

  @JsonKey(required: true)
  final String repo;

  @JsonKey(required: true)
  final DatasetKind kind;

  /// The branch of [repo] to read.
  ///
  /// For producers, the store's branch, which fetching reads at its head.
  /// For consumers, the branch `external_data update` moves [commit] to; if
  /// null, the repository's default branch.
  final String? branch;

  /// For consumers, the pinned commit of [repo].
  final String? commit;

  /// For consumers, the folder of [repo] holding the files.
  final String? source;

  /// For producers, the folder of the store holding the files, each at
  /// `<prefix>/<first hash char>/<sha256>.<extension>`.
  final String? prefix;

  /// The git-ignored folder, relative to the repository root, that the files
  /// are copied to.
  @JsonKey(required: true)
  final String dest;

  /// The [dest] folder of the repository at [root].
  Directory destIn(Directory root) =>
      Directory(p.joinAll([root.path, ...p.posix.split(dest)]));

  /// The sha256 of each file, by its path relative to [dest] (and, for
  /// consumers, to [source]). Sorted by path.
  @JsonKey(required: true)
  final Map<String, String> files;

  Map<String, dynamic> toJson() => _$LockfileToJson(this);

  String encode() => '${const JsonEncoder.withIndent('  ').convert(this)}\n';

  void write(File file) => file.writeAsStringSync(encode());

  Lockfile copyWith({String? commit, Map<String, String>? files}) => Lockfile(
    repo: repo,
    kind: kind,
    branch: branch,
    commit: commit ?? this.commit,
    source: source,
    prefix: prefix,
    dest: dest,
    files: files ?? this.files,
  );

  /// The [repo] commit or branch the files are read at.
  String get ref => switch (this) {
    Lockfile(kind: DatasetKind.consumer, :final commit?) => commit,
    Lockfile(kind: DatasetKind.producer, :final branch?) => branch,
    _ => throw StateError('Invalid lockfile: ${validate()}'),
  };

  /// Where the file at [path] is in [repo]: under [source] for consumers,
  /// and at `<prefix>/<first hash char>/<sha256>.<extension>` for producers.
  String remotePath(String path) => switch ((this, files[path])) {
    (_, null) => throw ArgumentError.value(path, 'path', 'not in the lockfile'),
    (Lockfile(kind: DatasetKind.consumer, source: '' || null), _) => path,
    (Lockfile(kind: DatasetKind.consumer, :final source), _) => '$source/$path',
    (Lockfile(kind: DatasetKind.producer, :final prefix), final hash?) =>
      '$prefix/${hash[0]}/$hash${p.posix.extension(path)}',
  };

  String? validate() {
    final Lockfile(:commit, :source, :prefix, :branch) = this;
    if (repo.split('/').length != 2 || PathProblem.of(repo) != null) {
      return '"repo" must be "owner/name", got "$repo"';
    }
    if (PathProblem.of(dest) case final problem?) {
      return '"dest" ${problem.message}';
    }
    // Each path and folder by its lowercase spelling, to catch two spellings
    // that the default macOS and Windows disks treat as one.
    final spellings = <String, String>{};
    for (final MapEntry(key: path, value: hash) in files.entries) {
      if (PathProblem.of(path) case final problem?) {
        return '"files" path "$path" ${problem.message}';
      }
      final segments = p.posix.split(path);
      for (var i = 1; i <= segments.length; i++) {
        final prefix = p.posix.joinAll(segments.take(i));
        final other = spellings.putIfAbsent(prefix.toLowerCase(), () => prefix);
        if (other != prefix) {
          return '"files" has "$other" and "$prefix", which are the same '
              'path on the default macOS and Windows disks';
        }
      }
      if (!_isLowercaseHex(hash, length: 64)) {
        return '"files" hash of "$path" must be a lowercase sha256, got "$hash"';
      }
    }
    switch (kind) {
      case DatasetKind.consumer:
        if (commit == null || !_isLowercaseHex(commit, length: 40)) {
          return 'consumers need a 40-character lowercase "commit"';
        }
        if (source == null) return 'consumers need a "source"';
        // An empty source is the repository's root.
        if (source.isNotEmpty) {
          if (PathProblem.of(source) case final problem?) {
            return '"source" ${problem.message}';
          }
        }
        if (prefix != null) return 'only producers have a "prefix"';
      case DatasetKind.producer:
        if (commit != null) {
          return 'producers don\'t pin a "commit": their store is '
              'content-addressed, so fetching reads the head of "branch"';
        }
        if (source != null) return 'only consumers have a "source"';
        if (branch == null) return 'producers need the store\'s "branch"';
        if (prefix == null || PathProblem.of(prefix) != null) {
          return 'producers need a "prefix" folder in the store';
        }
    }
    if (branch != null && branch.isEmpty) return '"branch" can\'t be empty';
    return null;
  }

  /// The lockfile of the dataset [name]:
  /// `<root>/external_data/<name>.lock.json`.
  static File fileOf(Directory root, String name) =>
      File(p.join(root.path, lockfilesDirectory, '$name$lockfileExtension'));

  /// Reads every lockfile in `<root>/external_data`, by dataset name.
  ///
  /// Throws a [LockfileException] on the first invalid one.
  static SplayTreeMap<String, Lockfile> readAll(Directory root) {
    final directory = Directory(p.join(root.path, lockfilesDirectory));
    final lockfiles = SplayTreeMap<String, Lockfile>();
    if (!directory.existsSync()) return lockfiles;
    for (final entity in directory.listSync()) {
      final name = p.basename(entity.path);
      if (entity is! File || !name.endsWith(lockfileExtension)) continue;
      final lockfile = Lockfile.read(entity);
      for (final MapEntry(key: dataset, value: other) in lockfiles.entries) {
        if (lockfile.destIn(root).overlaps(other.destIn(root))) {
          throw LockfileException(
            entity.path,
            '"dest" "${lockfile.dest}" overlaps the dest of $dataset, '
            '"${other.dest}"',
          );
        }
      }
      lockfiles[name.substring(0, name.length - lockfileExtension.length)] =
          lockfile;
    }
    return lockfiles;
  }
}

/// Why a lockfile path isn't a relative, normalized POSIX path.
enum PathProblem {
  empty('can\'t be empty'),
  backslash('must use "/" separators'),
  absolute('must be relative'),
  notNormalized('must be normalized, without empty, "." or ".." segments');

  const PathProblem(this.message);

  final String message;

  /// What makes [path] unusable as a lockfile path, or null if it's a
  /// relative, normalized POSIX path.
  static PathProblem? of(String path) {
    if (path.isEmpty) return empty;
    if (path.contains(r'\')) return backslash;
    if (path.startsWith('/')) return absolute;
    if (path.split('/').any((s) => s.isEmpty || s == '.' || s == '..')) {
      return notNormalized;
    }
    return null;
  }
}

/// Whether [value] is [length] lowercase hexadecimal digits, as git commits
/// and sha256 hashes are written.
bool _isLowercaseHex(String value, {required int length}) =>
    value.length == length &&
    value.codeUnits.every(
      (c) => (c >= 0x30 && c <= 0x39) || (c >= 0x61 && c <= 0x66),
    );

extension DirectoryOverlap on Directory {
  /// Whether this and [other] are the same folder, or one is inside the
  /// other, ignoring case as the default macOS and Windows disks do.
  bool overlaps(Directory other) {
    final path = p.normalize(absolute.path).toLowerCase();
    final otherPath = p.normalize(other.absolute.path).toLowerCase();
    return p.equals(path, otherPath) ||
        p.isWithin(path, otherPath) ||
        p.isWithin(otherPath, path);
  }
}
