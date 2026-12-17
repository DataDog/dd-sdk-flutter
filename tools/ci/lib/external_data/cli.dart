// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:io';

import 'package:args/command_runner.dart';

import 'backend.dart';
import 'commands/fetch_command.dart';
import 'commands/publish_command.dart';
import 'commands/update_command.dart';
import 'commands/verify_command.dart';

/// Runs `external_data` with [arguments], and returns the exit code.
///
/// [reader] downloads datasets, with the GitHub API when `GH_TOKEN` is set
/// and git otherwise. [publisher] uploads producer files, with git and the
/// developer's own credentials even when `GH_TOKEN` is set, since uploads
/// need write access.
Future<int> runExternalData(
  List<String> arguments, {
  required Directory root,
  ExternalDataBackend? reader,
  ExternalDataBackend? publisher,
  StringSink? out,
  StringSink? err,
}) async {
  reader ??= backendFromEnvironment();
  publisher ??= RetryingBackend(GitBackend());
  out ??= stdout;
  err ??= stderr;
  final runner =
      CommandRunner<int>(
          'external_data',
          'Fetches, verifies, updates, and publishes the test data that '
              'external_data/*.lock.json pins outside this repository.',
        )
        ..addCommand(FetchCommand(root, reader, out))
        ..addCommand(VerifyCommand(root, out))
        ..addCommand(UpdateCommand(root, reader, out))
        ..addCommand(PublishCommand(root, publisher, out));
  try {
    return await runner.run(arguments) ?? 0;
  } on UsageException catch (e) {
    err.writeln(e);
    return 64;
  } on Exception catch (e) {
    err.writeln(e);
    return 1;
  }
}
