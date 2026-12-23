// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'package:datadog_flutter_plugin/datadog_flutter_plugin.dart';
import 'package:datadog_session_replay/datadog_session_replay.dart';
import 'package:flutter/widgets.dart';
import 'package:benchmark_app/benchmark/benchmark_config.dart';

/// Builds the Datadog configuration for a launch.
DatadogConfiguration datadogConfiguration(BenchmarkLaunch launch, BenchmarkConfig config) {
  final configuration = DatadogConfiguration(
    clientToken: config.clientToken.isEmpty ? 'pub00000000000000000000000000000000' : config.clientToken,
    env: config.env,
    site: config.site,
    service: 'flutter-benchmark',
    version: BenchmarkConfig.buildId,
    rumConfiguration: DatadogRumConfiguration(
      applicationId: config.applicationId.isEmpty ? '00000000-0000-0000-0000-000000000000' : config.applicationId,
      sessionSamplingRate: 100,
      // Keep SDK self-telemetry out of the measurement.
      telemetrySampleRate: 0,
    ),
  );

  if (launch.run == BenchmarkRun.instrumented) {
    configuration.enableSessionReplay(launch.scenario.sessionReplayConfiguration);
  }
  return configuration;
}

/// Wraps the app root with the widget each run needs.
///
/// [SessionReplayCapture] contains a [RumUserActionDetector], so the baseline
/// adds one on its own: both runs then track the same RUM actions.
class BenchmarkAppRoot extends StatelessWidget {
  const BenchmarkAppRoot({super.key, required this.launch, required this.child});

  final BenchmarkLaunch launch;
  final Widget child;

  @override
  Widget build(BuildContext context) {
    final rum = DatadogSdk.instance.rum;
    if (rum == null) return child;

    if (launch.run == BenchmarkRun.instrumented) {
      if (DatadogSessionReplay.instance case final sessionReplay?) {
        // The key registers the capture root with Session Replay.
        return SessionReplayCapture(
          key: const ValueKey('benchmark_capture'),
          rum: rum,
          sessionReplay: sessionReplay,
          child: child,
        );
      }
    }
    return RumUserActionDetector(rum: rum, child: child);
  }
}
