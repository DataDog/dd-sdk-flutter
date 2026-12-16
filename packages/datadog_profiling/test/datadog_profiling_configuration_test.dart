// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'package:datadog_profiling/datadog_profiling.dart';
import 'package:flutter_test/flutter_test.dart';

void main() {
  final cases = <String, (DatadogProfilingConfiguration, Map<String, Object?>)>{
    'all null': (const DatadogProfilingConfiguration(), {}),
    'both rates': (
      const DatadogProfilingConfiguration(
        applicationLaunchSampleRate: 100,
        continuousSampleRate: 0,
      ),
      {'applicationLaunchSampleRate': 100.0, 'continuousSampleRate': 0.0},
    ),
    'negative rate clamps to 0': (
      const DatadogProfilingConfiguration(continuousSampleRate: -5),
      {'continuousSampleRate': 0.0},
    ),
    'rate above 100 clamps to 100': (
      const DatadogProfilingConfiguration(applicationLaunchSampleRate: 150),
      {'applicationLaunchSampleRate': 100.0},
    ),
    'NaN rate is omitted': (
      const DatadogProfilingConfiguration(continuousSampleRate: double.nan),
      {},
    ),
    'custom endpoint passes through': (
      const DatadogProfilingConfiguration(
        customEndpoint: 'https://x.test/api/v2/profile',
      ),
      {'customEndpoint': 'https://x.test/api/v2/profile'},
    ),
    'ANR trigger passes through': (
      const DatadogProfilingConfiguration(enableAnrTrigger: false),
      {'enableAnrTrigger': false},
    ),
  };

  for (final MapEntry(key: name, value: (configuration, expected))
      in cases.entries) {
    test('toJson: $name', () {
      expect(configuration.toJson(), expected);
    });
  }
}
