// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:io';

import 'package:external_data/cli.dart';
import 'package:git/git.dart';
import 'package:logging/logging.dart';
import 'package:path/path.dart' as p;

/// Manages the files that live outside this repository, such as shared
/// conformance fixtures and golden images.
///
/// Each set of files, a dataset, is pinned by `external_data/<name>.lock.json`
/// at the repository root, which records the repository it comes from and the
/// sha256 of every file:
///
/// * `fetch` downloads the datasets into their git-ignored `dest` folders,
///   from a local cache when it can.
/// * `verify` checks, offline, that every `dest` matches its lockfile.
/// * `update` moves a dataset that another repository owns to its latest
///   files.
/// * `publish` uploads the files this repository renders, such as goldens, to
///   their store, and pins them.
///
/// Run with `--help` for every command and option, and see the "External test
/// data" section of CONTRIBUTING.md.
Future<void> main(List<String> arguments) async {
  _configureLogging();
  final repository = await GitDir.fromExisting(
    p.dirname(Platform.script.toFilePath()),
    allowSubdirectory: true,
  );
  exitCode = await runExternalData(
    arguments,
    root: Directory(repository.path),
    logger: Logger('external_data'),
  );
}

/// Sends warnings and above to stderr, so CI surfaces them even when stdout
/// is captured, and everything else to stdout.
///
/// It enables [hierarchicalLoggingEnabled], so that `--verbose` can give the
/// tool's logger a lower level than the root.
void _configureLogging({Level level = Level.INFO}) {
  hierarchicalLoggingEnabled = true;
  Logger.root.level = level;
  Logger.root.onRecord.listen((record) {
    if (record.level >= Level.WARNING) {
      stderr.writeln(record.message);
    } else {
      stdout.writeln(record.message);
    }
  });
}
