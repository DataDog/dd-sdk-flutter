// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:async';
import 'dart:ui';

import 'package:flutter/gestures.dart';
import 'package:flutter/rendering.dart';
import 'package:flutter/services.dart';
import 'package:flutter/widgets.dart';

/// Drives the app the way a finger would, from inside the app.
class InputDriver {
  InputDriver();

  static const _device = 42;
  static const _frame = Duration(milliseconds: 16);

  int _nextPointer = 1000;
  final Stopwatch _clock = Stopwatch()..start();

  FlutterView get _view => WidgetsBinding.instance.platformDispatcher.implicitView!;

  Size get screenSize => _view.physicalSize / _view.devicePixelRatio;

  Offset at(double x, double y) => Offset(screenSize.width * x, screenSize.height * y);

  Duration get _now => _clock.elapsed;

  void _dispatch(PointerEvent event) => GestureBinding.instance.handlePointerEvent(event);

  Future<void> tap(Offset position, {Duration hold = const Duration(milliseconds: 70)}) async {
    final pointer = _nextPointer++;
    _dispatch(PointerAddedEvent(timeStamp: _now, position: position, device: _device, viewId: _view.viewId));
    _dispatch(
      PointerDownEvent(
        timeStamp: _now,
        pointer: pointer,
        position: position,
        device: _device,
        viewId: _view.viewId,
      ),
    );
    await Future<void>.delayed(hold);
    _dispatch(
      PointerUpEvent(timeStamp: _now, pointer: pointer, position: position, device: _device, viewId: _view.viewId),
    );
    _dispatch(PointerRemovedEvent(timeStamp: _now, position: position, device: _device, viewId: _view.viewId));
  }

  /// Moves a finger from [from] to [to] over [duration].
  ///
  /// With [settle], the finger stops before lifting so the scroll ends where
  /// it is (no fling). Without it, the release velocity turns into a fling.
  Future<void> drag(
    Offset from,
    Offset to, {
    Duration duration = const Duration(milliseconds: 300),
    bool settle = false,
    Curve curve = Curves.linear,
  }) async {
    final pointer = _nextPointer++;
    _dispatch(PointerAddedEvent(timeStamp: _now, position: from, device: _device, viewId: _view.viewId));
    _dispatch(
      PointerDownEvent(timeStamp: _now, pointer: pointer, position: from, device: _device, viewId: _view.viewId),
    );

    final steps = (duration.inMicroseconds / _frame.inMicroseconds).ceil().clamp(1, 1000);
    var last = from;
    for (var i = 1; i <= steps; i++) {
      await Future<void>.delayed(_frame);
      final position = Offset.lerp(from, to, curve.transform(i / steps))!;
      _dispatch(
        PointerMoveEvent(
          timeStamp: _now,
          pointer: pointer,
          position: position,
          delta: position - last,
          device: _device,
          viewId: _view.viewId,
        ),
      );
      last = position;
    }

    if (settle) {
      // Hold still long enough for the velocity tracker to read ~0.
      for (var i = 0; i < 8; i++) {
        await Future<void>.delayed(_frame);
        _dispatch(
          PointerMoveEvent(timeStamp: _now, pointer: pointer, position: last, device: _device, viewId: _view.viewId),
        );
      }
    }
    _dispatch(PointerUpEvent(timeStamp: _now, pointer: pointer, position: last, device: _device, viewId: _view.viewId));
    _dispatch(PointerRemovedEvent(timeStamp: _now, position: last, device: _device, viewId: _view.viewId));
  }

  /// A quick swipe, for pages and flings.
  Future<void> swipe(Offset from, Offset to) => drag(from, to, duration: const Duration(milliseconds: 180));

  /// Finds the first widget of type [T] matching [where] that a tap at its
  /// center would actually hit: on screen, not covered by another route, not
  /// ignoring pointers.
  Offset? find<T extends Widget>({bool Function(T widget)? where}) {
    final root = WidgetsBinding.instance.rootElement;
    if (root == null) return null;
    Offset? found;

    void visit(Element element) {
      if (found != null) return;
      final widget = element.widget;
      if (widget is T && (where == null || where(widget))) {
        final center = _hittableCenter(element);
        if (center != null) {
          found = center;
          return;
        }
      }
      element.visitChildren(visit);
    }

    root.visitChildren(visit);
    return found;
  }

  /// The state of the first visible [StatefulWidget] whose state is [S] and
  /// matches [where].
  S? findState<S extends State>({bool Function(S state)? where}) {
    final root = WidgetsBinding.instance.rootElement;
    if (root == null) return null;
    S? found;

    void visit(Element element) {
      if (found != null) return;
      if (element is StatefulElement &&
          element.state is S &&
          (where == null || where(element.state as S)) &&
          _hittableCenter(element) != null) {
        found = element.state as S;
        return;
      }
      element.visitChildren(visit);
    }

    root.visitChildren(visit);
    return found;
  }

  Offset? _hittableCenter(Element element) {
    final renderObject = element.renderObject;
    if (renderObject is! RenderBox || !renderObject.attached || !renderObject.hasSize) return null;
    final center = renderObject.localToGlobal(renderObject.size.center(Offset.zero));
    final screen = Offset.zero & screenSize;
    if (!screen.contains(center)) return null;

    final result = HitTestResult();
    WidgetsBinding.instance.hitTestInView(result, center, _view.viewId);
    for (final entry in result.path) {
      if (identical(entry.target, renderObject)) return center;
    }
    return null;
  }

  /// Types [text] into the visible text field one character at a time, the
  /// way the platform keyboard reports edits, then submits it.
  Future<bool> typeText(String text, {Duration perChar = const Duration(milliseconds: 140)}) async {
    final field = findState<EditableTextState>();
    if (field == null) return false;
    var value = const TextEditingValue();
    for (final char in text.characters) {
      final next = '${value.text}$char';
      value = TextEditingValue(
        text: next,
        selection: TextSelection.collapsed(offset: next.length),
      );
      field.updateEditingValue(value);
      await Future<void>.delayed(perChar);
    }
    field.performAction(field.widget.textInputAction ?? TextInputAction.done);
    return true;
  }
}
