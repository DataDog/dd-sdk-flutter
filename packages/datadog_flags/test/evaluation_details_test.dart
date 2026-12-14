// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'package:datadog_flags/datadog_flags.dart';
import 'package:datadog_flags/datadog_flags_internal.dart';
import 'package:openfeature_dart_client_sdk/openfeature_dart_client_sdk.dart'
    as openfeature;
import 'package:test/test.dart';

import 'package:datadog_flags/src/flags_log.dart';
import 'package:datadog_flags/src/intake_platform.dart';
import 'package:datadog_flags/src/precompute_response.dart';

void main() {
  group('telemetry policy', () {
    for (final testCase in [
      (
        name: 'uses pseudonymous evaluations and full exposures by default',
        metadata: <String, Object>{},
        evaluations: TelemetryDetailLevel.pseudonymous,
        exposures: TelemetryDetailLevel.full,
      ),
      (
        name: 'uses full evaluations only when legacy consent is true',
        metadata: <String, Object>{
          datadogObserveFullEvaluationDataMetadata: true,
        },
        evaluations: TelemetryDetailLevel.full,
        exposures: TelemetryDetailLevel.full,
      ),
      (
        name: 'resolves categories independently',
        metadata: <String, Object>{
          datadogTelemetryPolicyEvaluationsMetadata: 'ANONYMOUS',
          datadogTelemetryPolicyExposuresMetadata: 'NONE',
        },
        evaluations: TelemetryDetailLevel.anonymous,
        exposures: TelemetryDetailLevel.none,
      ),
    ]) {
      test(testCase.name, () {
        final policy = readTelemetryPolicy(testCase.metadata);

        expect(policy.evaluations, testCase.evaluations);
        expect(policy.exposures, testCase.exposures);
      });
    }

    test('fails each malformed category closed and warns for each value', () {
      final warnings = <String>[];
      final logger = FlagsLogger(
        log: (message, {name = '', level = 0, error}) {
          warnings.add(message);
        },
      );

      final policy = readTelemetryPolicy({
        datadogTelemetryPolicyEvaluationsMetadata: 'FUTURE',
        datadogTelemetryPolicyExposuresMetadata: 1,
        datadogObserveFullEvaluationDataMetadata: true,
      }, logger: logger);

      expect(policy.evaluations, TelemetryDetailLevel.none);
      expect(policy.exposures, TelemetryDetailLevel.none);
      expect(warnings, hasLength(2));
    });

    test('writes only client-level category narrowing', () {
      expect(
        telemetryPolicyMetadata(trackEvaluations: true, trackExposures: true),
        isEmpty,
      );
      expect(
        telemetryPolicyMetadata(trackEvaluations: false, trackExposures: false),
        {
          datadogTelemetryPolicyEvaluationsMetadata: 'NONE',
          datadogTelemetryPolicyExposuresMetadata: 'NONE',
        },
      );
    });
  });

  group('RUM admission', () {
    for (final level in TelemetryDetailLevel.values) {
      final action = level == TelemetryDetailLevel.none
          ? 'suppresses'
          : 'tracks';
      test('${level.wireName} $action the root', () {
        final details = DatadogFlagEvaluationDetails<bool>(
          flagKey: 'flag',
          value: true,
          valueType: DatadogFlagValueType.boolean,
          variant: 'on',
          reason: 'TARGETING_MATCH',
          evaluatedAtMs: 123,
          telemetryPolicy: TelemetryPolicy(evaluations: level),
          doLog: true,
          isPresentInAssignment: true,
        );

        expect(
          shouldTrackRumEvaluation(details),
          level != TelemetryDetailLevel.none,
        );
      });
    }

    test('tracks a configured DEFAULT evaluation', () {
      final details = DatadogFlagEvaluationDetails<bool>(
        flagKey: 'flag',
        value: true,
        valueType: DatadogFlagValueType.boolean,
        variant: 'on',
        reason: 'DEFAULT',
        evaluatedAtMs: 123,
        telemetryPolicy: const TelemetryPolicy(),
        allocationKey: 'allocation',
        doLog: true,
        isPresentInAssignment: true,
      );

      expect(shouldTrackRumEvaluation(details), isTrue);
    });

    for (final (allocationKey, variant) in <(String?, String?)>[
      (null, 'on'),
      ('', 'on'),
      ('allocation', null),
      ('allocation', ''),
    ]) {
      test('does not track an incomplete DEFAULT evaluation '
          '($allocationKey, $variant)', () {
        final details = DatadogFlagEvaluationDetails<bool>(
          flagKey: 'flag',
          value: false,
          valueType: DatadogFlagValueType.boolean,
          variant: variant,
          reason: 'DEFAULT',
          evaluatedAtMs: 123,
          telemetryPolicy: const TelemetryPolicy(),
          allocationKey: allocationKey,
          doLog: false,
          isPresentInAssignment: true,
        );

        expect(shouldTrackRumEvaluation(details), isFalse);
      });
    }
  });

  test('normalizes OpenFeature details into the Datadog root shape', () {
    final largeSerial = int.parse('9007199254740993');
    final details = openfeature.FlagEvaluationDetails<Object>(
      flagKey: 'checkout',
      value: 7,
      variant: 'seven',
      reason: 'TARGETING_MATCH',
      flagMetadata: {
        datadogEvaluationTimestampMetadata: 123,
        datadogObserveFullEvaluationDataMetadata: true,
        datadogTelemetryPolicyExposuresMetadata: 'NONE',
        datadogInternalAllocationKeyMetadata: 'allocation',
        datadogInternalDoLogMetadata: true,
        datadogVariationTypeMetadata: 'integer',
        datadogSerialIdMetadata: largeSerial,
        datadogTargetingRuleKeyMetadata: 'rule',
        datadogExposureCacheHitMetadata: false,
        '__dd_feature.hook': 'public',
        '__dd_exposure_feature.exp': true,
        '__dd_evaluation_feature.eval': 2.0,
      },
    );

    final normalized = normalizeOpenFeatureEvaluationDetails(details);

    expect(normalized.flagKey, 'checkout');
    expect(normalized.value, 7);
    expect(normalized.valueType, DatadogFlagValueType.integer);
    expect(normalized.variant, 'seven');
    expect(normalized.reason, 'TARGETING_MATCH');
    expect(normalized.evaluatedAtMs, 123);
    expect(normalized.telemetryPolicy.evaluations, TelemetryDetailLevel.full);
    expect(normalized.telemetryPolicy.exposures, TelemetryDetailLevel.none);
    expect(normalized.allocationKey, 'allocation');
    expect(normalized.targetingRuleKey, 'rule');
    expect(normalized.serialId, isWebFlagsIntake ? isNull : largeSerial);
    expect(normalized.doLog, isTrue);
    expect(normalized.isPresentInAssignment, isTrue);
    expect(normalized.exposureCacheHit, isFalse);
    expect(normalized.features?.publicHook, {'hook': 'public'});
    expect(normalized.features?.exposureEvent, {'exp': true});
    expect(normalized.features?.evaluationEvent, {'eval': 2.0});
  });

  test('preserves an absent exposure cache verdict', () {
    final normalized = normalizeNativeEvaluationDetails(
      FlagDetails<bool>(key: 'flag', value: true, flagMetadata: const {}),
      dateProvider: () => DateTime.fromMillisecondsSinceEpoch(456),
    );

    expect(normalized.evaluatedAtMs, 456);
    expect(normalized.exposureCacheHit, isNull);
  });

  test('preserves an effective OpenFeature ERROR over provider metadata', () {
    final normalized = normalizeOpenFeatureEvaluationDetails(
      openfeature.FlagEvaluationDetails<bool>(
        flagKey: 'flag',
        value: false,
        reason: 'ERROR',
        flagMetadata: const {
          datadogInternalEvaluationReasonMetadata: 'TARGETING_MATCH',
          datadogInternalAllocationKeyMetadata: 'allocation',
          datadogInternalDoLogMetadata: true,
        },
      ),
    );

    expect(normalized.reason, 'ERROR');
    expect(normalized.isPresentInAssignment, isFalse);
    expect(shouldTrackRumEvaluation(normalized), isFalse);
  });

  test('preserves an effective runtime DEFAULT over provider metadata', () {
    final normalized = normalizeOpenFeatureEvaluationDetails(
      openfeature.FlagEvaluationDetails<bool>(
        flagKey: 'flag',
        value: false,
        reason: 'DEFAULT',
        flagMetadata: const {
          datadogInternalEvaluationReasonMetadata: 'TARGETING_MATCH',
          datadogInternalAllocationKeyMetadata: 'allocation',
        },
      ),
    );

    expect(normalized.reason, 'DEFAULT');
    expect(normalized.variant, isNull);
    expect(normalized.isPresentInAssignment, isFalse);
  });

  test('uses provider reason for cached OpenFeature provenance', () {
    final normalized = normalizeOpenFeatureEvaluationDetails(
      openfeature.FlagEvaluationDetails<bool>(
        flagKey: 'flag',
        value: true,
        variant: 'on',
        reason: 'CACHED',
        flagMetadata: const {
          datadogInternalEvaluationReasonMetadata: 'TARGETING_MATCH',
        },
      ),
    );

    expect(normalized.reason, 'TARGETING_MATCH');
  });

  test('drops invalid routed feature values at the normalized boundary', () {
    final normalized = normalizeNativeEvaluationDetails(
      FlagDetails<bool>(
        key: 'flag',
        value: true,
        flagMetadata: {
          '__dd_feature.string': 'value',
          '__dd_feature.boolean': true,
          '__dd_feature.integer': 2,
          '__dd_feature.double': 2.5,
          '__dd_feature.nan': double.nan,
          '__dd_exposure_feature.infinity': double.infinity,
          '__dd_exposure_feature.negative-infinity': double.negativeInfinity,
          '__dd_exposure_feature.list': <Object>[],
          '__dd_evaluation_feature.map': <String, Object>{},
        },
      ),
    );

    expect(normalized.features?.publicHook, {
      'string': 'value',
      'boolean': true,
      'integer': 2,
      'double': 2.5,
    });
    expect(normalized.features?.exposureEvent, isNull);
    expect(normalized.features?.evaluationEvent, isNull);
  });

  test('normalizes routed feature destinations as immutable maps', () {
    final normalized = normalizeNativeEvaluationDetails(
      FlagDetails<bool>(
        key: 'flag',
        value: true,
        flagMetadata: const {
          '__dd_feature.hook': 'public',
          '__dd_exposure_feature.exp': true,
          '__dd_evaluation_feature.eval': 2.0,
        },
      ),
    );

    expect(
      () => normalized.features!.publicHook!['new'] = 'value',
      throwsUnsupportedError,
    );
    expect(
      () => normalized.features!.exposureEvent!['new'] = true,
      throwsUnsupportedError,
    );
    expect(
      () => normalized.features!.evaluationEvent!['new'] = 3,
      throwsUnsupportedError,
    );
  });

  test('uses one fallback for a negative evaluation timestamp', () {
    var reads = 0;
    final normalized = normalizeOpenFeatureEvaluationDetails(
      openfeature.FlagEvaluationDetails<bool>(
        flagKey: 'flag',
        value: true,
        flagMetadata: const {datadogEvaluationTimestampMetadata: -1},
      ),
      dateProvider: () {
        reads += 1;
        return DateTime.fromMillisecondsSinceEpoch(456);
      },
    );

    expect(normalized.evaluatedAtMs, 456);
    expect(reads, 1);
  });

  test('isolates a failing evaluation clock', () {
    final before = DateTime.now().millisecondsSinceEpoch;
    final normalized = normalizeNativeEvaluationDetails(
      const FlagDetails<bool>(key: 'flag', value: true),
      dateProvider: () => throw StateError('clock failed'),
    );
    final after = DateTime.now().millisecondsSinceEpoch;

    expect(normalized.value, isTrue);
    expect(normalized.evaluatedAtMs, inInclusiveRange(before, after));
  });

  test('replaces a negative evaluation clock value', () {
    final before = DateTime.now().millisecondsSinceEpoch;
    final timestamp = evaluationTimestamp(
      () => DateTime.fromMillisecondsSinceEpoch(-1),
    );
    final after = DateTime.now().millisecondsSinceEpoch;

    expect(timestamp, inInclusiveRange(before, after));
  });

  for (final testCase in [
    (reason: 'TARGETING_MATCH', variant: 'on', expected: true),
    (reason: 'TARGETING_MATCH', variant: null, expected: false),
    (reason: 'ERROR', variant: 'on', expected: false),
  ]) {
    test('derives assignment presence from ${testCase.reason} and '
        '${testCase.variant ?? 'no variant'}', () {
      final normalized = normalizeOpenFeatureEvaluationDetails(
        openfeature.FlagEvaluationDetails<bool>(
          flagKey: 'flag',
          value: true,
          variant: testCase.variant,
          reason: testCase.reason,
          flagMetadata: const {
            datadogInternalAllocationKeyMetadata: 'allocation',
          },
        ),
      );

      expect(normalized.isPresentInAssignment, testCase.expected);
    });
  }

  test('normalizes a native error with its effective runtime default', () {
    final normalized = normalizeNativeEvaluationDetails(
      const FlagDetails(
        key: 'flag',
        value: false,
        error: FlagEvaluationError.typeMismatch,
        flagMetadata: {datadogEvaluationTimestampMetadata: 789},
      ),
    );

    expect(normalized.value, isFalse);
    expect(normalized.valueType, DatadogFlagValueType.boolean);
    expect(normalized.reason, 'ERROR');
    expect(normalized.errorCode, openfeature.ErrorCode.typeMismatch);
    expect(normalized.evaluatedAtMs, 789);
    expect(normalized.isPresentInAssignment, isFalse);
  });

  group('observeFullEvaluationData', () {
    for (final value in [null, false, true]) {
      test('parses ${value ?? 'absent'} from precompute attributes', () {
        final response = PrecomputeResponse.fromJson({
          'data': {
            'attributes': {
              'flags': <String, Object?>{},
              'observeFullEvaluationData': ?value,
            },
          },
        });

        expect(
          response.data.attributes.observeFullEvaluationData,
          value == true,
        );
      });

      test('round trips ${value ?? 'absent'} through the snapshot', () {
        final data = FlagsData(
          flags: const {},
          context: const FlagsEvaluationContext(targetingKey: 'subject'),
          date: DateTime.fromMillisecondsSinceEpoch(1),
          observeFullEvaluationData: value == true,
        );

        final restored = FlagsData.fromJson(data.toJson());

        expect(restored.observeFullEvaluationData, value == true);
      });
    }
  });

  test('uses the requested hook value type after generic type erasure', () {
    final details = openfeature.FlagEvaluationDetails<Object>(
      flagKey: 'number',
      value: 12.0,
      flagMetadata: const {datadogVariationTypeMetadata: 'number'},
    );

    expect(
      normalizeOpenFeatureEvaluationDetails(
        details,
        requestedValueType: openfeature.FlagValueType.integer,
      ).valueType,
      DatadogFlagValueType.integer,
    );
    expect(
      normalizeOpenFeatureEvaluationDetails(
        details,
        requestedValueType: openfeature.FlagValueType.double,
      ).valueType,
      DatadogFlagValueType.double,
    );
  });
}
