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
import 'package:benchmark_app/catalog/catalog.dart';

/// How often the vitals are uploaded.
const _reportInterval = Duration(seconds: 10);

const _title = 'Catalog';

/// Entry point of the benchmark: picks the run from the launch arguments,
/// starts the vitals, sets up the Datadog SDK, runs the catalog and plays the
/// tour. Without a scenario, runs the plain catalog: no SDK, no vitals, no
/// tour.
Future<void> runBenchmark() async {
  final launch = await BenchmarkLaunch.resolve();
  if (launch == null) {
    runApp(const CatalogApp(title: _title));
    return;
  }
  debugPrint('[Benchmark] Starting $launch');
  final config = await BenchmarkConfig.load();

  // Start measuring before the SDK starts, so its startup cost is included.
  await _startVitals(launch, config);

  if (!config.hasSdkCredentials) {
    debugPrint(
      '[Benchmark] DD_CLIENT_TOKEN / DD_APPLICATION_ID are not set in dd.env: '
      'the SDK runs, but its uploads are rejected (see README.md).',
    );
  }

  await DatadogSdk.runApp(datadogConfiguration(launch, config), TrackingConsent.granted, () async {
    final datadog = DatadogSdk.instance;
    datadog.rum?.addAttribute('benchmark.scenario', launch.scenario.name);
    datadog.rum?.addAttribute('benchmark.run', launch.run.name);
    datadog.rum?.addAttribute('benchmark.build', BenchmarkConfig.buildId);

    final tour = CatalogTour();
    runApp(
      BenchmarkAppRoot(
        launch: launch,
        child: CatalogApp(
          title: _title,
          // Session Replay records inside RUM views, so both runs track them.
          navigatorObservers: [
            DatadogNavigationObserver(datadogSdk: datadog),
            tour.navigatorObserver,
          ],
        ),
      ),
    );
    _startTour(tour);
  });
}

Future<void> _startVitals(BenchmarkLaunch launch, BenchmarkConfig config) {
  if (config.apiKey.isEmpty) {
    debugPrint('[Benchmark] DD_API_KEY is not set in dd.env: vitals are sampled but not uploaded.');
  }
  return BenchmarkRunnerChannel.startVitals(
    apiKey: config.apiKey,
    site: config.site.name,
    interval: _reportInterval,
    tags: [
      'scenario:${launch.scenario.name}',
      'run:${launch.run.name}',
      'env:${config.env}',
      'build:${BenchmarkConfig.buildId}',
      'sdk_version:${DatadogSdk.sdkVersion}',
      'flutter_mode:${kReleaseMode ? 'release' : (kProfileMode ? 'profile' : 'debug')}',
    ],
  );
}

void _startTour(CatalogTour tour) {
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
