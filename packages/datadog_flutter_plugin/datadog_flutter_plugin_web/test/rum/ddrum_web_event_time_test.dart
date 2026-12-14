// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.
@TestOn('browser')
library;

import 'dart:js_interop';
import 'dart:js_interop_unsafe';

import 'package:datadog_flutter_plugin_platform_interface/datadog_flutter_plugin_platform_interface.dart';
import 'package:datadog_flutter_plugin_web/src/rum/ddrum_web.dart';
import 'package:datadog_flutter_plugin_web/src/rum/rum_web_plugin.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:web/web.dart' as web;

typedef _Submit = Future<void> Function(DdRumWeb rum, DateTime timestamp);

void main() {
  late RumWebPluginImpl plugin;
  late DdRumWeb rum;
  late List<({double eventTime, JSObject event})> captured;

  setUp(() {
    captured = [];
    plugin = RumWebPluginImpl();
    final options = JSObject()
      ..['addEvent'] =
          ((JSNumber time, JSObject event, JSObject context, JSAny? _) {
            captured.add((eventTime: time.toDartDouble, event: event));
          }).toJS;
    plugin.onRumStart(options as OnRumStartOptions);
    rum = DdRumWeb(webPlugin: plugin);
  });

  final submissions = <String, _Submit>{
    'addAction': (rum, timestamp) =>
        rum.addAction(timestamp, RumActionType.tap, 'action', {}),
    'addError': (rum, timestamp) => rum.addError(
      timestamp,
      'error',
      RumErrorSource.source,
      StackTrace.empty,
      null,
      {},
    ),
    'addErrorInfo': (rum, timestamp) => rum.addErrorInfo(
      timestamp,
      'error',
      RumErrorSource.source,
      StackTrace.empty,
      null,
      {},
    ),
    'stopResourceWithErrorInfo': (rum, timestamp) async {
      await rum.startResource(
        timestamp,
        'key',
        RumHttpMethod.get,
        'https://x.test',
        {},
      );
      await rum.stopResourceWithErrorInfo(
        timestamp,
        'key',
        'error',
        'type',
        {},
      );
    },
  };

  for (final MapEntry(key: name, value: submit) in submissions.entries) {
    test('$name uses performance.now() for eventTime', () async {
      // The Dart timestamp is deliberately far from the current time. eventTime
      // must come from the browser's relative clock, not from the timestamp.
      final timestamp = DateTime.utc(2020);

      final before = web.window.performance.now();
      await submit(rum, timestamp);
      final after = web.window.performance.now();

      expect(captured, hasLength(1));
      expect(captured.single.eventTime, inInclusiveRange(before, after));
      expect(
        (captured.single.event['date'] as JSNumber).toDartInt,
        timestamp.millisecondsSinceEpoch,
      );
    });
  }
}
