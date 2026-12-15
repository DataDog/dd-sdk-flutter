// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'package:datadog_flutter_plugin/datadog_flutter_plugin.dart';
import 'package:flutter/foundation.dart';

import 'package:benchmark_app/benchmark/runner_channel.dart';

/// What the SDK does during a benchmark run.
enum BenchmarkRun {
  /// RUM only.
  baseline,

  /// RUM plus the feature under test (Session Replay).
  instrumented;

  static BenchmarkRun? tryParse(String? value) => BenchmarkRun.values.asNameMap()[value];
}

/// The scenario measured. Each one fixes how Session Replay is configured in
/// the [BenchmarkRun.instrumented] run
enum BenchmarkScenario {
  /// Session Replay with the SDK's default privacy
  sessionReplay,

  /// Nothing masked except sensitive inputs, and touches recorded
  sessionReplayUnmasked,

  /// Like [sessionReplayUnmasked], with [TextCaptureMode.highFidelity]: every
  /// paragraph is rasterized and uploaded as an image.
  sessionReplayHighFidelity,

  /// Like [sessionReplayUnmasked], recorded with the composition tree pipeline.
  sessionReplayCompositionTree;

  static BenchmarkScenario? tryParse(String? value) => BenchmarkScenario.values.asNameMap()[value];
}

/// Credentials and settings compiled into the app with
/// `--dart-define-from-file=benchmark_config.json`. See README.md.
class BenchmarkCredentials {
  const BenchmarkCredentials._();

  static const clientToken = String.fromEnvironment('DD_CLIENT_TOKEN');
  static const applicationId = String.fromEnvironment('DD_APPLICATION_ID');

  /// API key used to submit the vitals metrics (not the RUM client token).
  static const apiKey = String.fromEnvironment('DD_API_KEY');
  static const env = String.fromEnvironment('DD_ENV', defaultValue: 'benchmarks');
  static const _siteName = String.fromEnvironment('DD_SITE', defaultValue: 'us1');

  /// Identifies the build in metric tags, usually the commit SHA.
  static const buildId = String.fromEnvironment('BENCHMARK_BUILD_ID', defaultValue: 'local');

  /// The site for both the SDK and the vitals upload. `DD_SITE` takes a
  /// [DatadogSite] name; `us1_fed` is accepted for GovCloud too.
  static DatadogSite get site =>
      _siteName == 'us1_fed' ? DatadogSite.us1Fed : DatadogSite.values.asNameMap()[_siteName] ?? DatadogSite.us1;

  static bool get hasSdkCredentials => clientToken.isNotEmpty && applicationId.isNotEmpty;
}

/// The scenario and run selected for this launch.
@immutable
final class BenchmarkLaunch {
  const BenchmarkLaunch({required this.scenario, required this.run});

  final BenchmarkScenario scenario;
  final BenchmarkRun run;

  /// Reads the launch arguments the host received:
  ///
  /// * iOS: `BENCHMARK_SCENARIO` / `BENCHMARK_RUN` environment variables
  ///   (Synthetics "Process Arguments").
  /// * Android: `synthetics.benchmark.scenario` / `synthetics.benchmark.run`
  ///   intent extras.
  ///
  /// Falls back to `--dart-define=BENCHMARK_SCENARIO=...` and
  /// `BENCHMARK_RUN`, which is handy with `flutter run`. Returns `null` when no
  /// scenario is selected: the app then runs the catalog with no SDK.
  static Future<BenchmarkLaunch?> resolve() async {
    final native = await BenchmarkRunnerChannel.launchArguments();
    final scenarioName = native['scenario'] ?? const String.fromEnvironment('BENCHMARK_SCENARIO');
    final runName = native['run'] ?? const String.fromEnvironment('BENCHMARK_RUN');

    final scenario = BenchmarkScenario.tryParse(scenarioName);
    final run = BenchmarkRun.tryParse(runName);
    if (scenario == null || run == null) {
      if (scenarioName.isNotEmpty || runName.isNotEmpty) {
        // ignore: avoid_print
        print(
          '[Benchmark] Unknown scenario "$scenarioName" or run "$runName". '
          'Scenarios: ${BenchmarkScenario.values.map((e) => e.name).join(', ')}. '
          'Runs: ${BenchmarkRun.values.map((e) => e.name).join(', ')}.',
        );
      }
      return null;
    }
    return BenchmarkLaunch(scenario: scenario, run: run);
  }

  @override
  String toString() => 'scenario=${scenario.name} run=${run.name}';
}
