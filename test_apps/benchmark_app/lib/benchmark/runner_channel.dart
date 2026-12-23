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
abstract final class BenchmarkRunnerChannel {
  static const _channel = MethodChannel('com.datadoghq.benchmarks/runner');

  /// The scenario and run the host was launched with.
  static Future<({String? scenario, String? run})> launchArguments() async {
    final arguments = await _invoke<Map<Object?, Object?>>('getLaunchArguments');
    return (scenario: arguments?['scenario'] as String?, run: arguments?['run'] as String?);
  }

  /// Starts sampling the vitals and uploading them every [interval].
  static Future<void> startVitals({
    required String apiKey,
    required String site,
    required List<String> tags,
    required Duration interval,
  }) => _invoke<void>('startVitals', {
    'apiKey': apiKey,
    'site': site,
    'tags': tags,
    'intervalSeconds': interval.inSeconds,
  });

  /// Adds gauges measured in Dart (frame timings, tour progress) to the next
  /// upload. Names are full metric names.
  static Future<void> recordGauges(Map<String, double> gauges) async {
    if (gauges.isEmpty) return;
    await _invoke<void>('recordGauges', {
      'timestamp': DateTime.now().millisecondsSinceEpoch ~/ 1000,
      'gauges': gauges,
    });
  }

  static Future<T?> _invoke<T>(String method, [Object? arguments]) async {
    try {
      return await _channel.invokeMethod<T>(method, arguments);
    } on MissingPluginException {
      debugPrint('[Benchmark] $method: no native benchmark code on this platform.');
    } on PlatformException catch (e) {
      debugPrint('[Benchmark] $method failed: $e');
    }
    return null;
  }
}
