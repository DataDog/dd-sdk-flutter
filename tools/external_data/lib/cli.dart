// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:io';

import 'package:args/command_runner.dart';
import 'package:logging/logging.dart';

import 'backend.dart';
import 'commands/fetch_command.dart';
import 'commands/publish_command.dart';
import 'commands/update_command.dart';
import 'commands/verify_command.dart';

/// Runs `external_data` with [arguments], logging to [logger], and returns
/// the exit code. `--verbose` lowers [logger]'s level to [Level.FINE], which
/// logs the git commands and HTTP requests the backends make; that needs
/// [hierarchicalLoggingEnabled], which `bin/external_data.dart` sets.
///
/// [reader] downloads datasets, with the GitHub API when `GH_TOKEN` is set
/// and git otherwise. [publisher] uploads producer files, with git and the
/// developer's own credentials even when `GH_TOKEN` is set, since uploads
/// need write access.
Future<int> runExternalData(
  List<String> arguments, {
  required Directory root,
  required Logger logger,
  ExternalDataBackend? reader,
  ExternalDataBackend? publisher,
}) async {
  reader ??= ExternalDataBackend.fromEnvironment(logger: logger);
  publisher ??= RetryingBackend(GitBackend(logger: logger), logger: logger);
  final runner =
      CommandRunner<int>(
          'external_data',
          'Fetches, verifies, updates, and publishes the test data that '
              'external_data/*.lock.json pins outside this repository.',
        )
        ..argParser.addFlag(
          'verbose',
          abbr: 'v',
          negatable: false,
          help: 'Logs the git commands and HTTP requests it makes.',
        )
        ..addCommand(FetchCommand(root, reader, logger))
        ..addCommand(VerifyCommand(root, logger))
        ..addCommand(UpdateCommand(root, reader, logger))
        ..addCommand(PublishCommand(root, publisher, logger));
  try {
    final results = runner.parse(arguments);
    if (results.flag('verbose')) logger.level = Level.FINE;
    return await runner.runCommand(results) ?? 0;
  } on UsageException catch (e) {
    logger.severe(e);
    return 64;
  } on Exception catch (e) {
    logger.severe(e);
    return 1;
  }
}
