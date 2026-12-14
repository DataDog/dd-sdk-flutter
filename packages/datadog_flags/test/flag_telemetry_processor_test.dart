// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'package:datadog_flags/datadog_flags.dart';
import 'package:datadog_flags/src/evaluation_aggregator.dart';
import 'package:datadog_flags/src/evaluation_details.dart';
import 'package:datadog_flags/src/exposure_logger.dart';
import 'package:datadog_flags/src/flag_telemetry_processor.dart';
import 'package:datadog_flags/src/flags_runtime.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  late FlagsRuntime runtime;

  setUp(() {
    runtime = FlagsRuntime(
      configuration: const DatadogFlagsConfiguration(
        trackEvaluations: false,
        trackExposures: false,
      ),
      datadogConfig: const DatadogFlagsConfig(
        clientToken: 'token',
        env: 'test',
        site: DatadogFlagsSite.us1,
      ),
      httpClient: MockClient((_) async => http.Response('{}', 202)),
    );
  });

  test('isolates evaluation and exposure writer failures', () {
    final aggregator = _Aggregator(runtime)..shouldThrow = true;
    final logger = _ExposureLogger(runtime)..shouldThrow = true;
    final processor = FlagTelemetryProcessor(aggregator, logger);

    final decision = processor.process(
      _details(cacheHit: false),
      const FlagsEvaluationContext(targetingKey: 'user-1'),
    );

    expect(aggregator.recorded, 1);
    expect(logger.admitted, 1);
    expect(decision.isExposure, isTrue);
    expect(decision.isCacheHit, isFalse);
  });

  for (final cacheHit in <bool?>[null, true, false]) {
    test('admits only an explicit cache miss ($cacheHit)', () {
      final aggregator = _Aggregator(runtime);
      final logger = _ExposureLogger(runtime);
      final decision = FlagTelemetryProcessor(aggregator, logger).process(
        _details(cacheHit: cacheHit),
        const FlagsEvaluationContext(targetingKey: 'user-1'),
      );

      expect(aggregator.recorded, 1);
      expect(logger.admitted, cacheHit == false ? 1 : 0);
      expect(decision.isExposure, cacheHit != null);
      expect(decision.isCacheHit, cacheHit ?? false);
    });
  }

  test('requires FULL exposure policy', () {
    final aggregator = _Aggregator(runtime);
    final logger = _ExposureLogger(runtime);

    final decision = FlagTelemetryProcessor(aggregator, logger).process(
      _details(
        cacheHit: false,
        policy: const TelemetryPolicy(
          exposures: TelemetryDetailLevel.pseudonymous,
        ),
      ),
      const FlagsEvaluationContext(targetingKey: 'user-1'),
    );

    expect(logger.admitted, 0);
    expect(decision.isExposure, isFalse);
  });

  test('admits a configured DEFAULT exposure', () {
    final aggregator = _Aggregator(runtime);
    final logger = _ExposureLogger(runtime);

    final decision = FlagTelemetryProcessor(aggregator, logger).process(
      _details(cacheHit: false, reason: 'DEFAULT'),
      const FlagsEvaluationContext(targetingKey: 'user-1'),
    );

    expect(logger.admitted, 1);
    expect(decision.isExposure, isTrue);
    expect(decision.isCacheHit, isFalse);
  });

  for (final allocationKey in <String?>[null, '']) {
    test('requires a non-empty allocation key ($allocationKey)', () {
      final aggregator = _Aggregator(runtime);
      final logger = _ExposureLogger(runtime);

      final decision = FlagTelemetryProcessor(aggregator, logger).process(
        _details(cacheHit: false, allocationKey: allocationKey),
        const FlagsEvaluationContext(targetingKey: 'user-1'),
      );

      expect(logger.admitted, 0);
      expect(decision.isExposure, isFalse);
    });
  }

  for (final variant in <String?>[null, '']) {
    test('requires a non-empty variant ($variant)', () {
      final aggregator = _Aggregator(runtime);
      final logger = _ExposureLogger(runtime);

      final decision = FlagTelemetryProcessor(aggregator, logger).process(
        _details(cacheHit: false, variant: variant),
        const FlagsEvaluationContext(targetingKey: 'user-1'),
      );

      expect(logger.admitted, 0);
      expect(decision.isExposure, isFalse);
    });
  }
}

DatadogFlagEvaluationDetails<Object?> _details({
  required bool? cacheHit,
  TelemetryPolicy policy = const TelemetryPolicy(),
  String reason = 'TARGETING_MATCH',
  String? allocationKey = 'allocation-a',
  String? variant = 'on',
}) => DatadogFlagEvaluationDetails(
  flagKey: 'flag',
  value: true,
  valueType: DatadogFlagValueType.boolean,
  variant: variant,
  reason: reason,
  evaluatedAtMs: 123,
  telemetryPolicy: policy,
  allocationKey: allocationKey,
  doLog: true,
  isPresentInAssignment: true,
  exposureCacheHit: cacheHit,
);

final class _Aggregator extends EvaluationAggregator {
  var recorded = 0;
  var shouldThrow = false;

  _Aggregator(super.runtime);

  @override
  void recordDetails({
    required DatadogFlagEvaluationDetails<Object?> details,
    required FlagsEvaluationContext? evaluationContext,
  }) {
    recorded += 1;
    if (shouldThrow) throw StateError('evaluation failed');
  }
}

final class _ExposureLogger extends ExposureLogger {
  var admitted = 0;
  var shouldThrow = false;

  _ExposureLogger(super.runtime);

  @override
  void admitExposure({
    required DatadogFlagEvaluationDetails<Object?> details,
    required FlagsEvaluationContext evaluationContext,
  }) {
    admitted += 1;
    if (shouldThrow) throw StateError('exposure failed');
  }
}
