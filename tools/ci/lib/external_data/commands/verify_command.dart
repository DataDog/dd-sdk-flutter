// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dataset_command.dart';

final class VerifyCommand extends DatasetCommand {
  VerifyCommand(super.root, super.logger);

  @override
  String get name => 'verify';

  @override
  String get description =>
      'Checks, offline, that the dest of each dataset matches its lockfile.';

  @override
  Future<int> run() async {
    var exitCode = 0;
    for (final MapEntry(key: name, value: lockfile)
        in selectedLockfiles().entries) {
      if (await destError(lockfile) case final error?) {
        logger.warning('$name: $error');
        exitCode = 1;
        continue;
      }
      final result = await verifyDest(lockfile);
      if (result.isUpToDate) {
        logger.info('$name: up to date');
      } else {
        logger.warning(result.describe(name));
        exitCode = 1;
      }
    }
    return exitCode;
  }
}
