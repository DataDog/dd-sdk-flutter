// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'package:datadog_flutter_plugin/datadog_flutter_plugin.dart';
import 'package:datadog_session_replay/datadog_session_replay.dart';
import 'package:flutter/widgets.dart';
import 'package:benchmark_app/benchmark/benchmark_config.dart';

/// Builds the Datadog configuration for a launch.
DatadogConfiguration datadogConfiguration(BenchmarkLaunch launch) {
  final configuration = DatadogConfiguration(
    clientToken: BenchmarkCredentials.clientToken.isEmpty
        ? 'pub00000000000000000000000000000000'
        : BenchmarkCredentials.clientToken,
    env: BenchmarkCredentials.env,
    site: BenchmarkCredentials.site,
    service: 'flutter-benchmark',
    version: BenchmarkCredentials.buildId,
    rumConfiguration: DatadogRumConfiguration(
      applicationId: BenchmarkCredentials.applicationId.isEmpty
          ? '00000000-0000-0000-0000-000000000000'
          : BenchmarkCredentials.applicationId,
      sessionSamplingRate: 100,
      // Keep SDK self-telemetry out of the measurement.
      telemetrySampleRate: 0,
    ),
  );

  if (launch.run == BenchmarkRun.instrumented) {
    configuration.enableSessionReplay(sessionReplayConfiguration(launch.scenario));
  }
  return configuration;
}

DatadogSessionReplayConfiguration sessionReplayConfiguration(BenchmarkScenario scenario) {
  switch (scenario) {
    case BenchmarkScenario.sessionReplay:
      return DatadogSessionReplayConfiguration(replaySampleRate: 100);
    case BenchmarkScenario.sessionReplayUnmasked:
      return DatadogSessionReplayConfiguration(
        replaySampleRate: 100,
        textAndInputPrivacyLevel: TextAndInputPrivacyLevel.maskSensitiveInputs,
        imagePrivacyLevel: ImagePrivacyLevel.maskNone,
        touchPrivacyLevel: TouchPrivacyLevel.show,
      );
    case BenchmarkScenario.sessionReplayHighFidelity:
      return DatadogSessionReplayConfiguration(
        replaySampleRate: 100,
        textAndInputPrivacyLevel: TextAndInputPrivacyLevel.maskSensitiveInputs,
        imagePrivacyLevel: ImagePrivacyLevel.maskNone,
        touchPrivacyLevel: TouchPrivacyLevel.show,
        textCaptureMode: TextCaptureMode.highFidelity,
      );
    case BenchmarkScenario.sessionReplayCompositionTree:
      return DatadogSessionReplayConfiguration(
        replaySampleRate: 100,
        textAndInputPrivacyLevel: TextAndInputPrivacyLevel.maskSensitiveInputs,
        imagePrivacyLevel: ImagePrivacyLevel.maskNone,
        touchPrivacyLevel: TouchPrivacyLevel.show,
        // TODO(composition-tree): select the composition tree recording
        // pipeline here once the Flutter SDK exposes it (iOS: featureFlags
        // [.compositionTreeRecording: true]). Until then this records the
        // same way as sessionReplayUnmasked.
      );
  }
}

/// Wraps the app root with the widget each run needs.
///
/// [SessionReplayCapture] contains a [RumUserActionDetector], so the baseline
/// adds one on its own: both runs then track the same RUM actions.
class BenchmarkAppRoot extends StatefulWidget {
  const BenchmarkAppRoot({super.key, required this.launch, required this.child});

  final BenchmarkLaunch? launch;
  final Widget child;

  @override
  State<BenchmarkAppRoot> createState() => _BenchmarkAppRootState();
}

class _BenchmarkAppRootState extends State<BenchmarkAppRoot> {
  final _captureKey = GlobalKey();

  @override
  Widget build(BuildContext context) {
    final rum = DatadogSdk.instance.rum;
    if (widget.launch == null || rum == null) return widget.child;

    final sessionReplay = DatadogSessionReplay.instance;
    if (widget.launch!.run == BenchmarkRun.instrumented && sessionReplay != null) {
      return SessionReplayCapture(
        key: _captureKey,
        rum: rum,
        sessionReplay: sessionReplay,
        child: widget.child,
      );
    }
    return RumUserActionDetector(rum: rum, child: widget.child);
  }
}

/// Navigator observers that track the app's screens as RUM views. Session
/// Replay records inside RUM views, so both runs need them.
List<NavigatorObserver> benchmarkNavigatorObservers() {
  if (DatadogSdk.instance.rum == null) return const [];
  return [DatadogNavigationObserver(datadogSdk: DatadogSdk.instance)];
}
