// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:async';

import 'package:flutter/cupertino.dart';
import 'package:flutter/gestures.dart';
import 'package:flutter/material.dart';

import 'package:benchmark_app/benchmark/tour/input_driver.dart';
import 'package:benchmark_app/catalog/catalog.dart';

/// A scripted visit of the catalog, repeated until the app is stopped.
///
/// Every launch plays the same gestures with the same pauses, so the baseline
/// and instrumented runs do the same work at the same time and their metrics
/// can be compared minute by minute.
///
/// Each lap opens every catalog item in menu order, uses its widgets the way
/// a person would (taps, toggles, slider drags, typing, swipes, scrolling),
/// and goes back to the menu. If a step can't find what it should tap, the
/// tour counts a failure and goes back to the menu so the next item starts
/// from a known state.
///
/// The tour runs inside the release app rather than with Flutter's widget test
/// framework (`WidgetTester`, `integration_test`): the benchmark has to measure
/// the app as users run it, in release mode on a real device, launched by
/// Synthetics, which can't start a test runner. So it sends the pointer events
/// itself, through `GestureBinding.handlePointerEvent` (see [InputDriver]).
class CatalogTour {
  /// Tracks the current route, and gives the tour a way back to the menu when
  /// a step fails. Must be in the app's `navigatorObservers`.
  NavigatorObserver get navigatorObserver => _observer;
  final _observer = _TourNavigatorObserver();

  final _input = InputDriver();

  /// Completed laps.
  int get laps => _laps;
  int _laps = 0;

  /// Steps that couldn't find what they should tap.
  int get failures => _failures;
  int _failures = 0;

  String _step = 'idle';

  static const _names = ['Ada Lovelace', 'Grace Hopper', 'Alan Turing', 'Katherine Johnson'];

  /// Plays laps until the app is stopped.
  Future<void> run() async {
    await _pause(2000); // let the first frame settle
    while (true) {
      await _lap();
      _laps++;
      _log('lap $_laps done ($_failures failed steps so far)');
    }
  }

  Future<void> _lap() async {
    await _backToMenu();

    // Skim the whole menu, then start from the top.
    _step = 'menu';
    await _readToEnd(Axis.vertical, page: 0.5, pauseMs: 700);
    await _scrollToStart(Axis.vertical, pauseMs: 400);

    await _visit(CatalogPage.buttonsChips, _buttons);
    await _visit(CatalogPage.inputs, _inputs);
    await _visit(CatalogPage.text, () => _readToEnd(Axis.vertical));
    await _visit(CatalogPage.images, () async {
      await _pause(6000); // look at the photos, including the network one
      await _readToEnd(Axis.vertical, pauseMs: 3000);
    });
    await _visit(CatalogPage.listsCards, _lists);
    await _visit(CatalogPage.navigation, _navigation);
    for (final page in CatalogSection.compositionTree.pages) {
      await _visit(page, page == CatalogPage.animated ? _animated : () => _readToEnd(Axis.vertical));
    }
  }

  /// Opens [page], plays [screen], then goes back to the menu.
  Future<void> _visit(CatalogPage page, Future<void> Function() screen) async {
    _step = page.name;
    if (!await _open(page)) return _fail('open ${page.name}');
    await _pause(1500); // push transition
    if (_route != page.name) return _fail('${page.name} did not open (route: $_route)');
    await screen();
    if (_route != page.name) return _fail('${page.name}: left the screen (route: $_route)');
    if (!await _tapBack()) return _fail('${page.name}: back');
    await _pause(1200);
  }

  // ---------------------------------------------------------------------------
  // Screens

  Future<void> _buttons() async {
    for (final label in const ['Elevated', 'Filled', 'Outlined', 'Plain']) {
      await _tapText(label);
      await _pause(500);
    }
    // Chips: toggle the filters and the choice back and forth.
    for (final label in const ['Modern', 'Small', 'Ancient', 'Medium', 'Modern', 'Ancient']) {
      await _tapText(label);
      await _pause(500);
    }
    await _tapWidget<FloatingActionButton>('fab');
    await _pause(800);
  }

  Future<void> _inputs() async {
    await _tapWidget<Switch>('switch', where: (w) => w.onChanged != null);
    await _pause(500);
    await _tapWidget<CupertinoSwitch>('cupertino switch');
    await _pause(500);
    await _tapWidget<Checkbox>('tristate checkbox', where: (w) => w.tristate);
    await _pause(500);
    await _tapWidget<Radio<int>>('radio', where: (w) => w.value == (_laps + 1) % 2);
    await _pause(500);

    await _dragWidget<Slider>('slider', dx: _laps.isEven ? 90 : -90);
    await _dragWidget<CupertinoSlider>('cupertino slider', dx: _laps.isEven ? -70 : 70);
    await _pause(500);

    await _revealAndTapText(_laps.isEven ? 'Month' : 'Day');
    await _pause(500);
    await _revealAndTapText(_laps.isEven ? 'Transit' : 'Satellite');
    await _pause(500);
    if (await _reveal(() => _input.find<TextField>()) == null) return _countFailure('inputs: text field');
    if (!await _input.typeText(_names[_laps % _names.length])) _countFailure('inputs: type name');
    await _pause(800);
  }

  Future<void> _lists() async {
    // Browse the horizontal list to its end and back.
    await _readToEnd(Axis.horizontal, page: 0.5, pauseMs: 700);
    await _scrollToStart(Axis.horizontal, pauseMs: 700);

    final tile = await _reveal(() => _input.find<SwitchListTile>());
    if (tile == null) return _countFailure('lists: notifications switch');
    await _input.tap(tile);
    await _pause(500);
    await _readToEnd(Axis.vertical);
  }

  Future<void> _navigation() async {
    for (final label in const ['Hotels', 'Saved', 'Search', 'Cars', 'Profile', 'Me', 'Flights', 'Explore', 'Home']) {
      await _tapText(label);
      await _pause(500);
    }

    // Swipe through the photo pages.
    if (await _reveal(() => _input.find<PageView>()) == null) return _countFailure('navigation: page view');
    final pages = _scrollable(Axis.horizontal);
    if (pages == null) return _countFailure('navigation: page view');
    for (var i = 0; i < 10 && pages.position.extentAfter > 1; i++) {
      final rect = _rectOf(pages);
      await _input.swipe(Offset(rect.right - 40, rect.center.dy), Offset(rect.left + 60, rect.center.dy));
      await _pause(900);
    }
  }

  Future<void> _animated() async {
    await _pause(3000);
    // Pause and resume the animations from the app bar.
    for (var i = 0; i < 2; i++) {
      await _tapWidget<IconButton>('pause', where: (b) => b.key == const ValueKey('animated_pause'));
      await _pause(1500);
    }
    // Add and remove the layer in the last case.
    for (var i = 0; i < 2; i++) {
      final button = await _reveal(
        () => _input.find<FilledButton>(where: (b) => b.key == const ValueKey('toggle_layer_button')),
      );
      if (button == null) return _countFailure('animated: toggle layer');
      await _input.tap(button);
      await _pause(1500);
    }
  }

  // ---------------------------------------------------------------------------
  // Scrolling
  //
  // Every drag is sized from the scroll position, so the tour never drags a
  // list past its end. Drags stop before lifting (no fling), so every run
  // scrolls the same distance.

  /// Less than this is left as is: a person doesn't drag for a few pixels.
  static const _minScroll = 24.0;

  /// The first visible scrollable along [axis] on the current screen.
  ScrollableState? _scrollable(Axis axis) =>
      _input.findState<ScrollableState>(where: (s) => axisDirectionToAxis(s.axisDirection) == axis);

  Rect _rectOf(ScrollableState scrollable) => switch (scrollable.context.findRenderObject()) {
    final RenderBox box => box.localToGlobal(Offset.zero) & box.size,
    _ => Rect.zero,
  };

  /// Scrolls [scrollable] by [delta] logical pixels (positive towards the end),
  /// at most what is left in that direction. Returns how far it moved.
  Future<double> _scrollBy(ScrollableState scrollable, double delta) async {
    final position = scrollable.position;
    final distance = delta.clamp(-position.extentBefore, position.extentAfter);
    if (distance.abs() < _minScroll) return 0;

    final rect = _rectOf(scrollable);
    final vertical = position.axis == Axis.vertical;
    final extent = vertical ? rect.height : rect.width;
    // The recognizer only starts scrolling once the finger moves past the slop.
    final travel = (distance.abs() + kTouchSlop).clamp(0, extent * 0.8);
    final forward = distance > 0;

    // Start near the edge the content moves away from, at the right margin
    // (vertical) so the finger stays off sliders, wheels and carousels.
    final Offset from;
    final Offset to;
    if (vertical) {
      final x = rect.right - 8;
      final y = forward ? rect.top + extent * 0.9 : rect.top + extent * 0.1;
      from = Offset(x, y);
      to = Offset(x, forward ? y - travel : y + travel);
    } else {
      final y = rect.center.dy;
      final x = forward ? rect.left + extent * 0.9 : rect.left + extent * 0.1;
      from = Offset(x, y);
      to = Offset(forward ? x - travel : x + travel, y);
    }

    final before = position.pixels;
    await _input.drag(from, to, duration: Duration(milliseconds: 250 + travel.round()), settle: true);
    return position.pixels - before;
  }

  /// Reads through the current screen to its end, a part of a screen at a
  /// time ([page] of the viewport), pausing on each.
  Future<void> _readToEnd(Axis axis, {double page = 0.6, int pauseMs = 1200}) async {
    final scrollable = _scrollable(axis);
    if (scrollable == null) return _countFailure('$_step: no ${axis.name} scrollable');
    for (var i = 0; i < 20 && scrollable.position.extentAfter > _minScroll; i++) {
      if (await _scrollBy(scrollable, scrollable.position.viewportDimension * page) == 0) break;
      await _pause(pauseMs);
    }
  }

  /// Scrolls back to the start of the current screen.
  Future<void> _scrollToStart(Axis axis, {int pauseMs = 600}) async {
    final scrollable = _scrollable(axis);
    if (scrollable == null) return _countFailure('$_step: no ${axis.name} scrollable');
    for (var i = 0; i < 20 && scrollable.position.extentBefore > _minScroll; i++) {
      if (await _scrollBy(scrollable, -scrollable.position.viewportDimension * 0.8) == 0) break;
      await _pause(pauseMs);
    }
  }

  /// Returns where [locate] finds its target. When it is not comfortably on
  /// screen, scrolls the current screen down until it is (centering it when it
  /// is partly visible), or as close as the list allows.
  Future<Offset?> _reveal(Offset? Function() locate) async {
    final height = _input.screenSize.height;
    for (var i = 0; i < 12; i++) {
      final target = locate();
      if (target != null && target.dy > height * 0.15 && target.dy < height * 0.9) return target;
      final scrollable = _scrollable(Axis.vertical);
      if (scrollable == null) return target;
      final position = scrollable.position;
      // Center a target that is already on screen; otherwise look further down.
      final delta = target != null ? target.dy - height * 0.5 : position.viewportDimension * 0.5;
      if (await _scrollBy(scrollable, delta) == 0) return target;
      await _pause(500);
    }
    return locate();
  }

  Future<void> _revealAndTapText(String text) async {
    final target = await _reveal(() => _input.find<Text>(where: (t) => t.data == text));
    if (target == null) return _countFailure('$_step: tap "$text"');
    await _input.tap(target);
  }

  // ---------------------------------------------------------------------------
  // Helpers

  String? get _route => _observer.current;

  /// Taps the menu tile for [page], scrolling the menu down to it.
  Future<bool> _open(CatalogPage page) async {
    final tile = await _reveal(() => _input.find<ListTile>(where: (t) => t.key == ValueKey(page)));
    if (tile == null) return false;
    await _input.tap(tile);
    return true;
  }

  /// Taps the visible [Text] showing [text], or counts a failure.
  Future<void> _tapText(String text) async {
    final position = _input.find<Text>(where: (t) => t.data == text);
    if (position == null) return _countFailure('$_step: tap "$text"');
    await _input.tap(position);
  }

  /// Taps the first visible [T] matching [where], or counts a failure.
  Future<void> _tapWidget<T extends Widget>(String what, {bool Function(T widget)? where}) async {
    final position = _input.find<T>(where: where);
    if (position == null) return _countFailure('$_step: tap $what');
    await _input.tap(position);
  }

  Future<void> _dragWidget<T extends Widget>(String what, {required double dx}) async {
    final center = _input.find<T>();
    if (center == null) return _countFailure('$_step: drag $what');
    await _input.drag(center, center + Offset(dx, 0), duration: const Duration(milliseconds: 500));
  }

  Future<bool> _tapBack() async {
    final position = _input.find<BackButtonIcon>() ?? _input.find<BackButton>();
    if (position == null) return false;
    await _input.tap(position);
    return true;
  }

  Future<void> _backToMenu() async {
    final navigator = _observer.navigator;
    if (navigator == null || _route == null) return;
    navigator.popUntil((route) => route.isFirst);
    await _pause(1500);
  }

  void _countFailure(String what) {
    _failures++;
    _log('step failed: $what (route: $_route)');
  }

  Future<void> _fail(String what) async {
    _countFailure(what);
    await _backToMenu();
  }

  Future<void> _pause(int ms) => Future<void>.delayed(Duration(milliseconds: ms));

  void _log(String message) => debugPrint('[Benchmark] $message');
}

/// Keeps the name of the top route; `null` on the catalog menu.
class _TourNavigatorObserver extends NavigatorObserver {
  final List<Route<dynamic>> _stack = [];

  /// Name of the top page route (dialogs and menus are ignored), `null` on the
  /// menu.
  String? get current {
    for (final route in _stack.reversed) {
      if (route is PageRoute) return route.isFirst ? null : route.settings.name;
    }
    return null;
  }

  @override
  void didPush(Route<dynamic> route, Route<dynamic>? previousRoute) => _stack.add(route);

  @override
  void didPop(Route<dynamic> route, Route<dynamic>? previousRoute) => _stack.remove(route);

  @override
  void didRemove(Route<dynamic> route, Route<dynamic>? previousRoute) => _stack.remove(route);

  @override
  void didReplace({Route<dynamic>? newRoute, Route<dynamic>? oldRoute}) {
    final index = oldRoute == null ? -1 : _stack.indexOf(oldRoute);
    if (index >= 0 && newRoute != null) {
      _stack[index] = newRoute;
    } else if (newRoute != null) {
      _stack.add(newRoute);
    }
  }
}
