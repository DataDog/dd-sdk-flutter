// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'package:flutter/foundation.dart';
import 'package:flutter/services.dart';

/// Talks to the benchmark code in the iOS (`ios/Runner/Benchmark`) and Android
/// (`android/app/src/main/kotlin/.../benchmark`) hosts.
///
/// The hosts sample CPU and memory on a background thread and submit them to
/// the Datadog metrics intake. Sampling stays native so the measurement
/// doesn't run on the Flutter UI thread it is measuring.
class BenchmarkRunnerChannel {
  const BenchmarkRunnerChannel._();

  static const _channel = MethodChannel('com.datadoghq.benchmarks/runner');

  /// The scenario and run the host was launched with. Keys: `scenario`, `run`.
  static Future<Map<String, String?>> launchArguments() async {
    try {
      final result = await _channel.invokeMapMethod<String, String?>('getLaunchArguments');
      return result ?? const {};
    } on MissingPluginException {
      return const {};
    }
  }

  /// Starts sampling the vitals and uploading them every [intervalSeconds].
  static Future<void> startVitals({
    required String apiKey,
    required String site,
    required List<String> tags,
    int intervalSeconds = 10,
  }) async {
    await _channel.invokeMethod<void>('startVitals', {
      'apiKey': apiKey,
      'site': site,
      'tags': tags,
      'intervalSeconds': intervalSeconds,
    });
  }

  /// Adds gauges measured in Dart (frame timings, tour progress) to the next
  /// upload. Names are full metric names.
  static Future<void> recordGauges(Map<String, double> gauges) async {
    if (gauges.isEmpty) return;
    try {
      await _channel.invokeMethod<void>('recordGauges', {
        'timestamp': DateTime.now().millisecondsSinceEpoch ~/ 1000,
        'gauges': gauges,
      });
    } on MissingPluginException {
      // No native vitals (e.g. before the host side is added): drop the gauges.
    } on PlatformException catch (e) {
      debugPrint('[Benchmark] recordGauges failed: $e');
    }
  }
}
