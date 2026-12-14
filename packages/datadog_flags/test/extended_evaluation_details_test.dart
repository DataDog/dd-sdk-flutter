// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'dart:convert';

import 'package:datadog_flags/datadog_flags_internal.dart';
import 'package:datadog_flags/src/flags_log.dart';
import 'package:datadog_flags/src/intake_platform.dart';
import 'package:openfeature_dart_client_sdk/openfeature_dart_client_sdk.dart'
    as openfeature;
import 'package:test/test.dart';

void main() {
  test('encodes only compact abbreviated wire keys', () {
    final encoded = encodeExtendedEvaluationDetailsWire(
      ExtendedEvaluationDetailsWire(
        parentEvaluations: [
          _wireParent(
            exposureCacheHit: false,
            features: const RoutedFeaturesWire(
              values: [
                RoutedFeatureWireEntry(key: 'second', value: 2),
                RoutedFeatureWireEntry(key: 'first', value: 1),
              ],
              publicHook: [1, 0],
              exposureEvent: [0],
              evaluationEvent: [1],
            ),
          ),
        ],
      ),
    );

    expect(
      encoded,
      '{"v":1,"p":[{"k":"parent","v":true,"t":"boolean",'
      '"vr":"parent-on","r":"TARGETING_MATCH","a":"allocation",'
      '"l":true,"p":true,"c":false,"f":{"v":[{"k":"second",'
      '"v":2},{"k":"first","v":1}],"h":[1,0],"x":[0],"e":[1]}}]}',
    );
    expect(encoded, isNot(contains('flagKey')));
    expect(encoded, isNot(contains('\n')));
  });

  test(
    'rehydrates parents in received order and copies root policy and time',
    () {
      final encoded = encodeExtendedEvaluationDetailsWire(
        ExtendedEvaluationDetailsWire(
          parentEvaluations: [
            _wireParent(flagKey: 'first', exposureCacheHit: false),
            _wireParent(flagKey: 'second', exposureCacheHit: true),
            _wireParent(flagKey: 'third'),
          ],
        ),
      )!;
      final root = _root(
        policy: const TelemetryPolicy(
          evaluations: TelemetryDetailLevel.anonymous,
          exposures: TelemetryDetailLevel.none,
        ),
      );

      final result = rehydrateEvaluationDetails(root, {
        datadogExtendedEvaluationDetailsMetadata: encoded,
      });

      expect(result.parentEvaluations.map((parent) => parent.flagKey), [
        'first',
        'second',
        'third',
      ]);
      expect(
        result.parentEvaluations.map((parent) => parent.exposureCacheHit),
        [false, true, null],
      );
      for (final parent in result.parentEvaluations) {
        expect(identical(parent.telemetryPolicy, root.telemetryPolicy), isTrue);
        expect(parent.evaluatedAtMs, root.evaluatedAtMs);
      }
      expect(
        () => result.parentEvaluations.add(_root()),
        throwsUnsupportedError,
      );
    },
  );

  for (final level in TelemetryDetailLevel.values) {
    final action = level == TelemetryDetailLevel.none ? 'suppresses' : 'tracks';
    test('parent inherits ${level.wireName} and $action RUM', () {
      final root = _root(policy: TelemetryPolicy(evaluations: level));
      final encoded = encodeExtendedEvaluationDetailsWire(
        ExtendedEvaluationDetailsWire(parentEvaluations: [_wireParent()]),
      )!;

      final parent = rehydrateEvaluationDetails(root, {
        datadogExtendedEvaluationDetailsMetadata: encoded,
      }).parentEvaluations.single;

      expect(identical(parent.telemetryPolicy, root.telemetryPolicy), isTrue);
      expect(
        shouldTrackRumEvaluation(parent),
        level != TelemetryDetailLevel.none,
      );
    });
  }

  test('maps unknown error codes to GENERAL and retains sanitized message', () {
    final result = _rehydrateRaw({
      'v': 1,
      'p': [
        {
          'k': 'parent',
          'r': 'ERROR',
          'ec': 'NATIVE_ONLY',
          'em': 'safe',
          'l': false,
          'p': false,
        },
      ],
    });

    expect(
      result.parentEvaluations.single.errorCode,
      openfeature.ErrorCode.general,
    );
    expect(result.parentEvaluations.single.errorMessage, 'safe');
  });

  for (final (valueType, value) in <(DatadogFlagValueType, Object)>[
    (DatadogFlagValueType.boolean, true),
    (DatadogFlagValueType.string, 'value'),
    (DatadogFlagValueType.integer, 3),
    (DatadogFlagValueType.double, 1.5),
    (
      DatadogFlagValueType.object,
      <String, Object?>{
        'nested': <Object?>[1, true, null],
      },
    ),
  ]) {
    test('round trips a ${valueType.name} parent value', () {
      final encoded = encodeExtendedEvaluationDetailsWire(
        ExtendedEvaluationDetailsWire(
          parentEvaluations: [_wireParent(value: value, valueType: valueType)],
        ),
      )!;

      final parent = rehydrateEvaluationDetails(_root(), {
        datadogExtendedEvaluationDetailsMetadata: encoded,
      }).parentEvaluations.single;
      expect(parent.valueType, valueType);
      expect(parent.value, value);
    });
  }

  test('preserves exact native serials and rejects browser-unsafe serials', () {
    final result = _rehydrateRaw({
      'v': 1,
      'p': [
        {
          'k': 'parent',
          'r': 'TARGETING_MATCH',
          's': 9007199254740992,
          'l': true,
          'p': true,
        },
      ],
    });

    if (isWebFlagsIntake) {
      expect(result.parentEvaluations, isEmpty);
    } else {
      expect(result.parentEvaluations.single.serialId, 9007199254740992);
    }
  });

  test('drops only malformed parents and treats optional null as absent', () {
    final warnings = <String>[];
    final result = _rehydrateRaw({
      'v': 1,
      'p': [
        {'k': 'valid', 'r': 'DEFAULT', 'l': false, 'p': false, 'c': null},
        {'k': null, 'r': 'DEFAULT', 'l': false, 'p': false},
        {
          'k': 'bad-optional',
          'r': 'DEFAULT',
          'l': false,
          'p': false,
          'c': 'false',
        },
        {'k': 'also-valid', 'r': 'ERROR', 'l': false, 'p': false},
      ],
    }, logger: _logger(warnings));

    expect(result.parentEvaluations.map((parent) => parent.flagKey), [
      'valid',
      'also-valid',
    ]);
    expect(result.parentEvaluations.first.exposureCacheHit, isNull);
    expect(warnings, hasLength(2));
  });

  for (final raw in [
    {'p': <Object?>[]},
    {'v': 2, 'p': <Object?>[]},
    {'v': 1, 'p': 'bad'},
  ]) {
    test('keeps the root and rejects unsupported envelope $raw', () {
      final root = _root();
      final result = _rehydrateRaw(raw, root: root);

      expect(identical(result.root, root), isTrue);
      expect(result.parentEvaluations, isEmpty);
    });
  }

  test('keeps the root for invalid JSON', () {
    final root = _root();
    final result = rehydrateEvaluationDetails(root, {
      datadogExtendedEvaluationDetailsMetadata: 'not-json',
    });

    expect(identical(result.root, root), isTrue);
    expect(result.parentEvaluations, isEmpty);
  });

  test('keeps the root for the wrong metadata type', () {
    final root = _root();
    final result = rehydrateEvaluationDetails(root, {
      datadogExtendedEvaluationDetailsMetadata: 1,
    });

    expect(identical(result.root, root), isTrue);
    expect(result.parentEvaluations, isEmpty);
  });

  test('validates feature entries and references lazily', () {
    final warnings = <String>[];
    final result = _rehydrateRaw({
      'v': 1,
      'p': [
        {
          'k': 'parent',
          'r': 'TARGETING_MATCH',
          'l': true,
          'p': true,
          'f': {
            'v': [
              {'k': 'good', 'v': 1},
              {'k': 42, 'v': true},
              {'k': 'bad-value', 'v': null},
            ],
            'h': [0, 1, -1, 0.5, 99, 0],
            'x': 'not-an-array',
            'e': [2],
          },
        },
      ],
    }, logger: _logger(warnings));

    expect(result.parentEvaluations.single.features?.publicHook, {'good': 1});
    expect(result.parentEvaluations.single.features?.exposureEvent, isNull);
    expect(result.parentEvaluations.single.features?.evaluationEvent, isNull);
    expect(warnings, hasLength(1));
    expect(
      () => result.parentEvaluations.single.features?.publicHook?['new'] = true,
      throwsUnsupportedError,
    );
  });

  test('keeps repeated valid feature references and supplied order', () {
    final result = _rehydrateRaw({
      'v': 1,
      'p': [
        {
          'k': 'parent',
          'r': 'TARGETING_MATCH',
          'l': true,
          'p': true,
          'f': {
            'v': [
              {'k': 'second', 'v': 2},
              {'k': 'first', 'v': 1},
            ],
            'h': [1, 0, 1],
          },
        },
      ],
    });

    expect(result.parentEvaluations.single.features?.publicHook?.keys, [
      'first',
      'second',
    ]);
  });

  test('enforces the 64-parent bound on encode and decode', () {
    final parents = List.generate(
      maxExtendedEvaluationParents,
      (index) => _wireParent(flagKey: '$index'),
    );
    expect(
      encodeExtendedEvaluationDetailsWire(
        ExtendedEvaluationDetailsWire(parentEvaluations: parents),
      ),
      isNotNull,
    );
    expect(
      encodeExtendedEvaluationDetailsWire(
        ExtendedEvaluationDetailsWire(
          parentEvaluations: [...parents, _wireParent()],
        ),
      ),
      isNull,
    );
    final result = _rehydrateRaw({
      'v': 1,
      'p': [
        for (var index = 0; index <= maxExtendedEvaluationParents; index++)
          {'k': '$index', 'r': 'DEFAULT', 'l': false, 'p': false},
      ],
    });
    expect(result.parentEvaluations, isEmpty);
  });

  test('accepts exactly 64KiB UTF-8 and rejects one additional byte', () {
    final empty = encodeExtendedEvaluationDetailsWire(
      ExtendedEvaluationDetailsWire(
        parentEvaluations: [_wireParent(sanitizedErrorMessage: '')],
      ),
    )!;
    final available = maxExtendedEvaluationBytes - utf8.encode(empty).length;
    final message =
        '${List.filled(available ~/ 3, '€').join()}'
        '${List.filled(available % 3, 'x').join()}';
    final exact = encodeExtendedEvaluationDetailsWire(
      ExtendedEvaluationDetailsWire(
        parentEvaluations: [_wireParent(sanitizedErrorMessage: message)],
      ),
    );

    expect(utf8.encode(exact!).length, maxExtendedEvaluationBytes);
    final root = _root();
    final decodedExact = rehydrateEvaluationDetails(root, {
      datadogExtendedEvaluationDetailsMetadata: exact,
    });
    expect(decodedExact.root, same(root));
    expect(decodedExact.parentEvaluations, hasLength(1));
    expect(decodedExact.parentEvaluations.single.flagKey, 'parent');

    final oneByteOver = '$exact ';
    expect(utf8.encode(oneByteOver).length, maxExtendedEvaluationBytes + 1);
    final decodedOver = rehydrateEvaluationDetails(root, {
      datadogExtendedEvaluationDetailsMetadata: oneByteOver,
    });
    expect(decodedOver.root, same(root));
    expect(decodedOver.parentEvaluations, isEmpty);

    expect(
      encodeExtendedEvaluationDetailsWire(
        ExtendedEvaluationDetailsWire(
          parentEvaluations: [_wireParent(sanitizedErrorMessage: '$message!')],
        ),
      ),
      isNull,
    );
  });

  test('rejects non-JSON values without throwing', () {
    expect(
      encodeExtendedEvaluationDetailsWire(
        ExtendedEvaluationDetailsWire(
          parentEvaluations: [_wireParent(value: double.nan)],
        ),
      ),
      isNull,
    );
  });
}

ExtendedEvaluationDetails<Object?> _rehydrateRaw(
  Object raw, {
  DatadogFlagEvaluationDetails<Object?>? root,
  FlagsLogger logger = const FlagsLogger(),
}) => rehydrateEvaluationDetails(root ?? _root(), {
  datadogExtendedEvaluationDetailsMetadata: jsonEncode(raw),
}, logger: logger);

FlagsLogger _logger(List<String> warnings) => FlagsLogger(
  log: (message, {name = '', level = 0, error}) => warnings.add(message),
);

ParentEvaluationDetailsWire _wireParent({
  String flagKey = 'parent',
  Object? value = true,
  DatadogFlagValueType valueType = DatadogFlagValueType.boolean,
  bool? exposureCacheHit,
  String? sanitizedErrorMessage,
  RoutedFeaturesWire? features,
}) => ParentEvaluationDetailsWire(
  flagKey: flagKey,
  value: value,
  valueType: valueType,
  variant: 'parent-on',
  reason: 'TARGETING_MATCH',
  sanitizedErrorMessage: sanitizedErrorMessage,
  allocationKey: 'allocation',
  doLog: true,
  isPresentInAssignment: true,
  exposureCacheHit: exposureCacheHit,
  features: features,
);

DatadogFlagEvaluationDetails<Object?> _root({
  TelemetryPolicy policy = const TelemetryPolicy(),
}) => DatadogFlagEvaluationDetails<Object?>(
  flagKey: 'root',
  value: true,
  valueType: DatadogFlagValueType.boolean,
  variant: 'root-on',
  reason: 'TARGETING_MATCH',
  evaluatedAtMs: 123,
  telemetryPolicy: policy,
  allocationKey: 'root-allocation',
  doLog: true,
  isPresentInAssignment: true,
  exposureCacheHit: false,
);
