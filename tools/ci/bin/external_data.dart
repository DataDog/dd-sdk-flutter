// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:io';

import 'package:ci_helpers/cli_logging.dart';
import 'package:ci_helpers/external_data/cli.dart';
import 'package:logging/logging.dart';

/// See `dart tools/ci/bin/external_data.dart --help`.
Future<void> main(List<String> arguments) async {
  final root = File.fromUri(Platform.script).parent.parent.parent.parent;
  configureCliLogging();
  exitCode = await runExternalData(
    arguments,
    root: root,
    logger: Logger('external_data'),
  );
}
