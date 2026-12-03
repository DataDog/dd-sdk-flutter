// Legacy API compatibility coverage.
// ignore_for_file: deprecated_member_use

// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'dart:async';

import 'package:datadog_flags/datadog_flags.dart' show DatadogFlags;
import 'package:datadog_flags_flutter/datadog_flags_flutter.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:mocktail/mocktail.dart';

class _MockClient extends Mock implements DatadogFlagsClient {}

void main() {
  const key = FlagsEvaluationContext.evaluationTelemetryOptOutKey;

  setUpAll(() => registerFallbackValue(FlagsEvaluationContext.empty));

  for (final optedOut in [false, true]) {
    test(
      'result before delegate resolution carries the RUM policy: optedOut=$optedOut',
      () async {
        final delegate = _MockClient();
        when(() => delegate.initialize(any())).thenAnswer((_) async {});
        final resolved = Completer<DatadogFlagsClient>();
        final client = DatadogFlutterFlagsClient(
          name: 'default',
          resolveDelegate: () => resolved.future,
          enableEvaluationTelemetryOptOutParameter: true,
          addRumFeatureFlagEvaluation: null,
        );
        final initializing = client.initialize(
          FlagsEvaluationContext(
            targetingKey: 'u',
            attributes: {key: optedOut},
          ),
        );
        final details = client.getBooleanDetails(
          key: 'flag',
          defaultValue: false,
        );
        expect(details.error, FlagEvaluationError.providerNotReady);
        expect(details.evaluationTelemetryOptedOut, optedOut);
        resolved.complete(delegate);
        await initializing;
      },
    );
  }

  test('shutdown clears the RUM policy on the retained wrapper', () async {
    final delegate = _MockClient();
    when(() => delegate.initialize(any())).thenAnswer((_) async {});
    when(() => delegate.shutdown()).thenAnswer((_) async {});
    final client = DatadogFlutterFlagsClient(
      name: 'default',
      resolveDelegate: () async => delegate,
      enableEvaluationTelemetryOptOutParameter: true,
      addRumFeatureFlagEvaluation: null,
    );
    await client.initialize(
      const FlagsEvaluationContext(targetingKey: 'u', attributes: {key: true}),
    );
    await client.shutdown();
    final details = client.getBooleanDetails(key: 'flag', defaultValue: false);
    expect(details.error, FlagEvaluationError.providerNotReady);
    expect(details.evaluationTelemetryOptedOut, isFalse);
    verify(() => delegate.shutdown()).called(1);
  });

  test('result from an unconfigured core keeps the wrapper opt-out', () async {
    // Without enable, the core returns a no-op client that lacks the option.
    final client = DatadogFlutterFlagsClient(
      name: 'default',
      resolveDelegate: () async => DatadogFlags().sharedClient(),
      enableEvaluationTelemetryOptOutParameter: true,
      addRumFeatureFlagEvaluation: null,
    );
    addTearDown(client.shutdown);
    await client.initialize(
      const FlagsEvaluationContext(targetingKey: 'u', attributes: {key: true}),
    );
    final details = client.getBooleanDetails(key: 'flag', defaultValue: false);
    expect(details.error, FlagEvaluationError.providerNotReady);
    expect(details.evaluationTelemetryOptedOut, isTrue);
  });
}
