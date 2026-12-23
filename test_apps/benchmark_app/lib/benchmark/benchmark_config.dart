// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'package:datadog_flutter_plugin/datadog_flutter_plugin.dart';
import 'package:datadog_session_replay/datadog_session_replay.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter_dotenv/flutter_dotenv.dart';

import 'package:benchmark_app/benchmark/runner_channel.dart';

/// What the SDK does during a benchmark run.
enum BenchmarkRun {
  /// RUM only.
  baseline,

  /// RUM plus the feature under test (Session Replay).
  instrumented,
}

/// The scenario measured. Each one fixes how Session Replay is configured in
/// the [BenchmarkRun.instrumented] run.
enum BenchmarkScenario {
  /// Session Replay with the SDK's default privacy.
  sessionReplay(unmasked: false),

  /// Nothing masked except sensitive inputs, and touches recorded.
  sessionReplayUnmasked,

  /// Like [sessionReplayUnmasked], with [TextCaptureMode.highFidelity]: every
  /// paragraph is rasterized and uploaded as an image.
  sessionReplayHighFidelity(textCaptureMode: TextCaptureMode.highFidelity),

  // TODO(composition-tree): select the composition tree recording pipeline
  // once the Flutter SDK exposes it (iOS: featureFlags
  // [.compositionTreeRecording: true]). Until then this records the same way
  // as sessionReplayUnmasked.
  /// Like [sessionReplayUnmasked], recorded with the composition tree pipeline.
  sessionReplayCompositionTree;

  const BenchmarkScenario({this.unmasked = true, this.textCaptureMode = TextCaptureMode.standard});

  final bool unmasked;
  final TextCaptureMode textCaptureMode;

  DatadogSessionReplayConfiguration get sessionReplayConfiguration => unmasked
      ? DatadogSessionReplayConfiguration(
          replaySampleRate: 100,
          textAndInputPrivacyLevel: TextAndInputPrivacyLevel.maskSensitiveInputs,
          imagePrivacyLevel: ImagePrivacyLevel.maskNone,
          touchPrivacyLevel: TouchPrivacyLevel.show,
          textCaptureMode: textCaptureMode,
        )
      : DatadogSessionReplayConfiguration(replaySampleRate: 100);
}

/// Credentials and settings read from the `dd.env` asset.
@immutable
final class BenchmarkConfig {
  const BenchmarkConfig._({
    required this.clientToken,
    required this.applicationId,
    required this.apiKey,
    required this.env,
    required this.site,
  });

  static Future<BenchmarkConfig> load() async {
    await dotenv.load(fileName: 'dd.env', isOptional: true);
    String read(String name, {String fallback = ''}) {
      final value = dotenv.maybeGet(name)?.trim() ?? '';
      return value.isEmpty ? fallback : value;
    }

    return BenchmarkConfig._(
      clientToken: read('DD_CLIENT_TOKEN'),
      applicationId: read('DD_APPLICATION_ID'),
      apiKey: read('DD_API_KEY'),
      env: read('DD_ENV', fallback: 'benchmarks'),
      site: DatadogSite.values.asNameMap()[read('DD_SITE')] ?? DatadogSite.us1,
    );
  }

  final String clientToken;
  final String applicationId;

  /// API key used to submit the vitals metrics (not the RUM client token).
  final String apiKey;
  final String env;

  /// The site for both the SDK and the vitals upload.
  final DatadogSite site;

  /// Identifies the build in metric tags, usually the commit SHA. The build
  /// script sets it with `--dart-define`, since it changes with every build.
  static const buildId = String.fromEnvironment('BENCHMARK_BUILD_ID', defaultValue: 'local');

  bool get hasSdkCredentials => clientToken.isNotEmpty && applicationId.isNotEmpty;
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
    final scenarioName = native.scenario ?? const String.fromEnvironment('BENCHMARK_SCENARIO');
    final runName = native.run ?? const String.fromEnvironment('BENCHMARK_RUN');

    if ((BenchmarkScenario.values.asNameMap()[scenarioName], BenchmarkRun.values.asNameMap()[runName]) case (
      final scenario?,
      final run?,
    )) {
      return BenchmarkLaunch(scenario: scenario, run: run);
    }
    if (scenarioName.isNotEmpty || runName.isNotEmpty) {
      debugPrint(
        '[Benchmark] Unknown scenario "$scenarioName" or run "$runName". '
        'Scenarios: ${BenchmarkScenario.values.map((e) => e.name).join(', ')}. '
        'Runs: ${BenchmarkRun.values.map((e) => e.name).join(', ')}.',
      );
    }
    return null;
  }

  @override
  String toString() => 'scenario=${scenario.name} run=${run.name}';
}
