// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import '../backend.dart';
import 'dataset_command.dart';

final class FetchCommand extends DatasetCommand {
  FetchCommand(super.root, this._backend, super.out);

  final ExternalDataBackend Function() _backend;

  @override
  String get name => 'fetch';

  @override
  String get description =>
      'Copies the files of each dataset to its dest, downloading only the '
      'ones not cached in .build/external-data.';

  @override
  Future<int> run() async {
    final backend = _backend();
    for (final MapEntry(key: name, value: lockfile)
        in selectedLockfiles().entries) {
      final result = await fetchDataset(name, lockfile, backend);
      out.writeln(result.describe(name));
    }
    return 0;
  }
}
