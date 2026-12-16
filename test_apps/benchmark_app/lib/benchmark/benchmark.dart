// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:async';

import 'package:datadog_flutter_plugin/datadog_flutter_plugin.dart';
import 'package:flutter/foundation.dart';
import 'package:flutter/widgets.dart';
import 'package:benchmark_app/benchmark/benchmark_config.dart';
import 'package:benchmark_app/benchmark/datadog_setup.dart';
import 'package:benchmark_app/benchmark/frame_stats.dart';
import 'package:benchmark_app/benchmark/runner_channel.dart';
import 'package:benchmark_app/benchmark/tour/catalog_tour.dart';

/// Entry point of the benchmark: picks the run from the launch arguments,
/// starts the vitals, sets up the Datadog SDK and runs the app.
class Benchmark {
  const Benchmark._();

  /// How often the vitals are uploaded.
  static const _reportInterval = Duration(seconds: 10);

  /// Runs the app. [app] builds the root widget for the launch (`null` when no
  /// scenario was selected), with the navigator observers the run needs.
  static Future<void> run({
    required Widget Function(BenchmarkLaunch? launch, List<NavigatorObserver> navigatorObservers) app,
  }) async {
    final launch = await BenchmarkLaunch.resolve();
    if (launch == null) {
      // Plain catalog: no SDK, no vitals, no tour.
      runApp(app(null, const []));
      return;
    }
    debugPrint('[Benchmark] Starting $launch');

    // Start measuring before the SDK starts, so its startup cost is included.
    await _startVitals(launch);

    if (!BenchmarkCredentials.hasSdkCredentials) {
      debugPrint(
        '[Benchmark] DD_CLIENT_TOKEN / DD_APPLICATION_ID are not set: the SDK '
        'runs, but its uploads are rejected. Build with '
        '--dart-define-from-file=benchmark_config.json (see README.md).',
      );
    }

    await DatadogSdk.runApp(datadogConfiguration(launch), TrackingConsent.granted, () async {
      final rum = DatadogSdk.instance.rum;
      rum?.addAttribute('benchmark.scenario', launch.scenario.name);
      rum?.addAttribute('benchmark.run', launch.run.name);
      rum?.addAttribute('benchmark.build', BenchmarkCredentials.buildId);

      final tour = CatalogTour();
      runApp(app(launch, [...benchmarkNavigatorObservers(), tour.navigatorObserver]));
      _startTour(tour);
    });
  }

  static Future<void> _startVitals(BenchmarkLaunch launch) async {
    if (BenchmarkCredentials.apiKey.isEmpty) {
      debugPrint('[Benchmark] DD_API_KEY is not set: vitals are sampled but not uploaded.');
    }
    try {
      await BenchmarkRunnerChannel.startVitals(
        apiKey: BenchmarkCredentials.apiKey,
        site: BenchmarkCredentials.site.name,
        intervalSeconds: _reportInterval.inSeconds,
        tags: [
          'scenario:${launch.scenario.name}',
          'run:${launch.run.name}',
          'env:${BenchmarkCredentials.env}',
          'build:${BenchmarkCredentials.buildId}',
          'sdk_version:${DatadogSdk.sdkVersion}',
          'flutter_mode:${kReleaseMode ? 'release' : (kProfileMode ? 'profile' : 'debug')}',
        ],
      );
    } catch (e) {
      debugPrint('[Benchmark] Could not start vitals: $e');
    }
  }

  static void _startTour(CatalogTour tour) {
    final frames = FrameStats()..start();

    Timer.periodic(_reportInterval, (_) {
      BenchmarkRunnerChannel.recordGauges({
        ...frames.drain(),
        'flutter.benchmark.tour.laps': tour.laps.toDouble(),
        'flutter.benchmark.tour.failures': tour.failures.toDouble(),
      });
    });

    unawaited(tour.run());
  }
}
