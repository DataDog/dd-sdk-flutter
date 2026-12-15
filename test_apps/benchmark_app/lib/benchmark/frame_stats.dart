// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:math' as math;
import 'dart:ui';

import 'package:flutter/scheduler.dart';

/// Collects Flutter's own frame timings.
class FrameStats {
  final List<FrameTiming> _timings = [];
  final Stopwatch _window = Stopwatch();
  bool _started = false;

  void start() {
    if (_started) return;
    _started = true;
    _window.start();
    SchedulerBinding.instance.addTimingsCallback(_onTimings);
  }

  void stop() {
    if (!_started) return;
    _started = false;
    SchedulerBinding.instance.removeTimingsCallback(_onTimings);
  }

  void _onTimings(List<FrameTiming> timings) => _timings.addAll(timings);

  /// Returns the gauges for the frames since the last call, and resets.
  Map<String, double> drain() {
    final elapsed = _window.elapsedMicroseconds / Duration.microsecondsPerSecond;
    _window.reset();
    final timings = List.of(_timings);
    _timings.clear();

    final refreshRate = PlatformDispatcher.instance.displays.firstOrNull?.refreshRate ?? 60;
    final budgetMs = 1000 / (refreshRate > 0 ? refreshRate : 60);

    if (timings.isEmpty) {
      return {'flutter.benchmark.frame.rate': 0};
    }

    double ms(Duration d) => d.inMicroseconds / 1000;
    final build = timings.map((t) => ms(t.buildDuration)).toList()..sort();
    final raster = timings.map((t) => ms(t.rasterDuration)).toList()..sort();
    final janky = timings.where((t) => ms(t.buildDuration) > budgetMs || ms(t.rasterDuration) > budgetMs).length;

    return {
      // Frames produced per second. Flutter only renders when something
      // changes, so this follows the tour's animations; compare runs, not
      // against the refresh rate.
      'flutter.benchmark.frame.rate': elapsed > 0 ? timings.length / elapsed : 0,
      'flutter.benchmark.frame.build.p50': _percentile(build, 50),
      'flutter.benchmark.frame.build.p90': _percentile(build, 90),
      'flutter.benchmark.frame.build.p99': _percentile(build, 99),
      'flutter.benchmark.frame.build.max': build.last,
      'flutter.benchmark.frame.raster.p50': _percentile(raster, 50),
      'flutter.benchmark.frame.raster.p90': _percentile(raster, 90),
      'flutter.benchmark.frame.raster.p99': _percentile(raster, 99),
      'flutter.benchmark.frame.raster.max': raster.last,
      // Share of frames (in %) where the UI or the raster thread missed the
      // display's frame budget.
      'flutter.benchmark.frame.jank': janky * 100 / timings.length,
    };
  }

  static double _percentile(List<double> sorted, int p) {
    final index = ((p / 100) * (sorted.length - 1)).round();
    return sorted[math.min(math.max(index, 0), sorted.length - 1)];
  }
}
