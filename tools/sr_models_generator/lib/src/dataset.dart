// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:io';

import 'package:external_data/commands/dataset_command.dart';
import 'package:external_data/commands/verify_command.dart';
import 'package:external_data/lockfile.dart';
import 'package:logging/logging.dart';
import 'package:meta/meta.dart';

/// The local copy of files of another repository, which
/// `external_data/<name>.lock.json` pins and `external_data` downloads.
@immutable
final class Dataset {
  const Dataset._({
    required this.directory,
    required this.repo,
    required this.commit,
    required this.source,
  });

  /// Reads the lockfile of the dataset [name] of the repository at [root],
  /// and checks, offline, that its files are downloaded and match it.
  static Future<Dataset> load(Directory root, String name) async {
    final file = Lockfile.fileOf(root, name);
    if (!file.existsSync()) {
      throw DatasetException('$name: no lockfile at ${file.path}');
    }
    final lockfile = Lockfile.read(file);
    final Lockfile(:commit, :source) = lockfile;
    if (commit == null || source == null) {
      throw DatasetException('$name: must be a consumer dataset');
    }
    final result = await VerifyCommand(
      root,
      Logger('sr_models_generator'),
    ).verifyDest(lockfile);
    if (!result.isUpToDate) throw DatasetException(result.describe(name));
    return Dataset._(
      directory: lockfile.destIn(root).path,
      repo: lockfile.repo,
      commit: commit,
      source: source,
    );
  }

  /// The folder holding the files.
  final String directory;

  /// The GitHub repository the files come from, as `owner/name`.
  final String repo;

  /// Full SHA of the [repo] commit the files are from.
  final String commit;

  /// The folder of [repo] the files are from.
  final String source;

  /// Browsable URL of the files at [commit].
  String get url => [
    'https://github.com/$repo/tree/$commit',
    if (source.isNotEmpty) source,
  ].join('/');

  /// The repository name and short commit, e.g. `rum-events-format 748d7fe`.
  @override
  String toString() => '${repo.split('/').last} ${commit.substring(0, 7)}';
}
