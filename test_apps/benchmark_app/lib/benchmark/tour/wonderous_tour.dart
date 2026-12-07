// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:async';

import 'package:wonders/benchmark/tour/input_driver.dart';
import 'package:wonders/common_libs.dart';

/// A scripted visit of Wonderous, repeated until the app is stopped.
///
/// Every launch plays the same gestures with the same pauses, so the baseline
/// and instrumented runs do the same work at the same time and their metrics
/// can be compared minute by minute.
///
/// If a step can't find what it should tap, the tour counts a failure and
/// goes back to the home screen so the next lap starts from a known state.
class WonderousTour {
  WonderousTour({InputDriver? driver}) : _input = driver ?? InputDriver();

  final InputDriver _input;

  /// Completed laps.
  int laps = 0;
  int failures = 0;
  String step = 'idle';
  bool _running = false;

  static const _queries = ['bowl', 'statue', 'mask', 'vase', 'coin', 'jade', 'gold', 'figure'];

  Future<void> run() async {
    if (_running) return;
    _running = true;
    await _pause(3000); // let the first screen finish its entrance animation
    await _intro();
    while (_running) {
      await _lap();
      laps++;
      _log('lap $laps done ($failures failed steps so far)');
    }
  }

  void stop() => _running = false;

  Future<void> _intro() async {
    if (!_location.startsWith(ScreenPaths.intro)) return;
    step = 'intro';
    for (var i = 0; i < 2; i++) {
      await _input.swipe(_input.at(0.85, 0.45), _input.at(0.15, 0.45));
      await _pause(1800);
    }
    if (!await _tapButton($strings.introSemanticEnterApp)) {
      settingsLogic.hasCompletedOnboarding.value = true;
      appRouter.go(ScreenPaths.home);
    }
    await _pause(3000);
  }

  Future<void> _lap() async {
    await _ensureHome();

    // Home: move to the next wonder, then pull up to open it.
    step = 'home';
    await _input.swipe(_input.at(0.85, 0.5), _input.at(0.15, 0.5));
    await _pause(2500);
    await _input.drag(_input.at(0.5, 0.75), _input.at(0.5, 0.3), duration: const Duration(milliseconds: 500));
    await _pause(2500);
    if (!_location.contains('/wonder/')) return _fail('open wonder details');

    // Editorial: read down the article, then scroll part of the way back.
    step = 'editorial';
    for (var i = 0; i < 7; i++) {
      await _input.drag(
        _input.at(0.5, 0.8),
        _input.at(0.5, 0.35),
        duration: const Duration(milliseconds: 450),
        settle: true,
      );
      await _pause(900);
    }
    for (var i = 0; i < 4; i++) {
      await _input.drag(
        _input.at(0.5, 0.35),
        _input.at(0.5, 0.8),
        duration: const Duration(milliseconds: 450),
        settle: true,
      );
      await _pause(900);
    }

    // Photo gallery: images come from the network.
    step = 'photos';
    if (!await _tapButton($strings.wonderDetailsTabLabelImages)) return _fail('photos tab');
    await _pause(2500);
    final center = _input.at(0.5, 0.45);
    for (final dir in const [Offset(-1, 0), Offset(0, -1), Offset(1, 0), Offset(-1, 0), Offset(0, 1), Offset(-1, 0)]) {
      await _input.swipe(center, center + dir * 180);
      await _pause(1100);
    }

    // Artifacts carousel.
    step = 'artifacts';
    if (!await _tapButton($strings.wonderDetailsTabLabelArtifacts)) return _fail('artifacts tab');
    await _pause(2500);
    for (var i = 0; i < 3; i++) {
      await _input.swipe(_input.at(0.8, 0.45), _input.at(0.25, 0.45));
      await _pause(1300);
    }

    // Artifact search: type a query and scroll the results.
    step = 'search';
    if (await _tapButton($strings.artifactsButtonBrowse)) {
      await _pause(2500);
      if (!await _input.typeText(_queries[laps % _queries.length])) _countFailure('type search query');
      await _pause(3000);
      for (var i = 0; i < 3; i++) {
        await _input.drag(_input.at(0.5, 0.85), _input.at(0.5, 0.45), duration: const Duration(milliseconds: 400));
        await _pause(1000);
      }
      if (!await _tapBack()) return _fail('leave search');
      await _pause(2000);
    } else {
      _countFailure('open search');
    }

    // Events, then the global timeline.
    step = 'events';
    if (!await _tapButton($strings.wonderDetailsTabLabelEvents)) return _fail('events tab');
    await _pause(2500);
    for (var i = 0; i < 3; i++) {
      await _input.drag(_input.at(0.5, 0.8), _input.at(0.5, 0.4), duration: const Duration(milliseconds: 450));
      await _pause(900);
    }
    step = 'timeline';
    if (await _tapButton($strings.eventsListButtonOpenGlobal)) {
      await _pause(3000);
      for (final up in const [true, true, false, true, false, false]) {
        final (from, to) = up ? (0.75, 0.3) : (0.3, 0.75);
        await _input.drag(_input.at(0.5, from), _input.at(0.5, to), duration: const Duration(milliseconds: 500));
        await _pause(1000);
      }
      if (!await _tapBack()) return _fail('leave timeline');
      await _pause(2000);
    } else {
      _countFailure('open timeline');
    }

    // Back to the home carousel.
    step = 'back home';
    if (!await _tapButton($strings.wonderDetailsTabSemanticBack)) return _fail('back home');
    await _pause(3000);
  }

  String get _location => appRouter.routeInformationProvider.value.uri.path;

  Future<bool> _tapButton(String semanticLabel) async {
    final position = _input.find<AppBtn>(where: (b) => b.semanticLabel == semanticLabel);
    if (position == null) return false;
    await _input.tap(position);
    return true;
  }

  Future<bool> _tapBack() async {
    final position = _input.find<BackBtn>();
    if (position == null) return false;
    await _input.tap(position);
    return true;
  }

  Future<void> _ensureHome() async {
    if (_location == ScreenPaths.home) return;
    appRouter.go(ScreenPaths.home);
    await _pause(3000);
  }

  void _countFailure(String what) {
    failures++;
    _log('step failed: $what (location: $_location)');
  }

  Future<void> _fail(String what) async {
    _countFailure(what);
    appRouter.go(ScreenPaths.home);
    await _pause(3000);
  }

  Future<void> _pause(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

  void _log(String message) => debugPrint('[Benchmark] $message');
}
