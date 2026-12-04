// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'dart:async';
import 'dart:convert';

import 'package:datadog_flags_flutter/datadog_flags_flutter.dart';
import 'package:datadog_flutter_plugin/datadog_flutter_plugin.dart';
import 'package:flutter_test/flutter_test.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:openfeature_dart_client_sdk/openfeature_dart_client_sdk.dart';
import 'package:openfeature_dart_client_sdk/openfeature_dart_client_sdk_experimental.dart'
    show createIsolatedOpenFeatureAPI;

class _Sdk extends Mock implements DatadogSdk {}

class _Rum extends Mock implements DatadogRum {}

class _Provider extends Mock implements FeatureProvider {}

final class _ThrowingAfterHook extends HookAdapter {
  @override
  void after(
    HookContext context,
    FlagEvaluationDetails<Object> details,
    HookHints hints,
  ) => throw StateError('after hook failed');
}

final class _ShutdownAfterHook extends HookAdapter {
  final DatadogProvider provider;

  _ShutdownAfterHook(this.provider);

  @override
  void after(
    HookContext context,
    FlagEvaluationDetails<Object> details,
    HookHints hints,
  ) => unawaited(provider.shutdown());
}

ResolutionDetails<bool> _resolutionWithParent(String policy) =>
    ResolutionDetails(
      value: true,
      variant: 'on',
      reason: 'TARGETING_MATCH',
      flagMetadata: {
        '__dd_telemetry_policy.evaluations': policy,
        '__dd_extended_evaluation_details':
            '{"v":1,"p":[{"k":"no-variant","v":"ignored",'
            '"t":"string","r":"TARGETING_MATCH","l":true,"p":true},'
            '{"k":"parent","v":"parent-value",'
            '"t":"string","vr":"parent-on","r":"TARGETING_MATCH",'
            '"l":true,"p":true}]}',
      },
    );

void main() {
  setUpAll(() => registerFallbackValue(EvaluationContext.empty));

  late _Rum rum;
  late OpenFeatureAPI api;
  late DatadogRumHook hook;

  setUp(() async {
    final sdk = _Sdk();
    rum = _Rum();
    when(() => sdk.rum).thenReturn(rum);
    final provider = _Provider();
    when(
      () => provider.metadata,
    ).thenReturn(const ProviderMetadata(name: 'test'));
    when(() => provider.resolveBooleanValue(any(), any(), any())).thenAnswer(
      (invocation) => switch (invocation.positionalArguments[0]) {
        'enabled' => ResolutionDetails(
          value: true,
          variant: 'on',
          reason: 'TARGETING_MATCH',
          flagMetadata: const {'__dd_observe_full_evaluation_data': true},
        ),
        'enabled-anonymous' => ResolutionDetails(
          value: true,
          variant: 'on',
          reason: 'TARGETING_MATCH',
          flagMetadata: const {
            '__dd_telemetry_policy.evaluations': 'ANONYMOUS',
          },
        ),
        'enabled-pseudonymous' => ResolutionDetails(
          value: true,
          variant: 'on',
          reason: 'TARGETING_MATCH',
          flagMetadata: const {
            '__dd_telemetry_policy.evaluations': 'PSEUDONYMOUS',
          },
        ),
        'enabled-none' => ResolutionDetails(
          value: true,
          variant: 'on',
          reason: 'TARGETING_MATCH',
          flagMetadata: const {'__dd_telemetry_policy.evaluations': 'NONE'},
        ),
        'enabled-with-parent' => _resolutionWithParent('FULL'),
        'enabled-with-parent-full' => _resolutionWithParent('FULL'),
        'enabled-with-parent-anonymous' => _resolutionWithParent('ANONYMOUS'),
        'enabled-with-parent-pseudonymous' => _resolutionWithParent(
          'PSEUDONYMOUS',
        ),
        'enabled-with-parent-none' => _resolutionWithParent('NONE'),
        'error-with-variant' => ResolutionDetails(
          value: false,
          variant: 'on',
          errorCode: ErrorCode.general,
          reason: 'ERROR',
        ),
        'error-reason' => ResolutionDetails(
          value: false,
          variant: 'on',
          reason: 'ERROR',
        ),
        'static' => ResolutionDetails(value: true, reason: 'STATIC'),
        'runtime-default' => ResolutionDetails(
          value: false,
          variant: 'off',
          reason: 'DEFAULT',
        ),
        _ => ResolutionDetails(
          value: invocation.positionalArguments[1] as bool,
          errorCode: ErrorCode.flagNotFound,
          reason: 'ERROR',
        ),
      },
    );
    api = createIsolatedOpenFeatureAPI();
    addTearDown(api.shutdown);
    await api.setProviderAndWait(provider);
    hook = DatadogRumHook(sdk: sdk);
  });

  test('tags the variant of a successful evaluation', () {
    final client = api.getClient()..addHooks([hook]);

    expect(client.getBooleanValue('enabled', false), isTrue);
    verify(() => rum.addFeatureFlagEvaluation('enabled', true)).called(1);
  });

  for (final (policy, expected) in [
    ('FULL', true),
    ('ANONYMOUS', true),
    ('PSEUDONYMOUS', true),
    ('NONE', false),
  ]) {
    final action = expected ? 'tracks' : 'suppresses';
    test('$policy evaluation policy $action RUM', () {
      final client = api.getClient()..addHooks([hook]);
      final flagKey = policy == 'FULL'
          ? 'enabled'
          : 'enabled-${policy.toLowerCase()}';

      expect(client.getBooleanValue(flagKey, false), isTrue);
      if (expected) {
        verify(() => rum.addFeatureFlagEvaluation(flagKey, true)).called(1);
      } else {
        verifyZeroInteractions(rum);
      }
    });
  }

  test('tags parent evaluations before the root', () {
    final client = api.getClient()..addHooks([hook]);

    expect(client.getBooleanValue('enabled-with-parent', false), isTrue);
    verifyInOrder([
      () => rum.addFeatureFlagEvaluation('parent', 'parent-value'),
      () => rum.addFeatureFlagEvaluation('enabled-with-parent', true),
    ]);
  });

  for (final (policy, expected) in [
    ('FULL', true),
    ('ANONYMOUS', true),
    ('PSEUDONYMOUS', true),
    ('NONE', false),
  ]) {
    final action = expected ? 'tracks' : 'suppresses';
    test('parent inherits $policy policy and $action RUM', () {
      final client = api.getClient()..addHooks([hook]);
      final flagKey = 'enabled-with-parent-${policy.toLowerCase()}';

      expect(client.getBooleanValue(flagKey, false), isTrue);
      if (expected) {
        verifyInOrder([
          () => rum.addFeatureFlagEvaluation('parent', 'parent-value'),
          () => rum.addFeatureFlagEvaluation(flagKey, true),
        ]);
      } else {
        verifyZeroInteractions(rum);
      }
    });
  }

  test('a failing parent RUM record does not suppress the root', () {
    when(
      () => rum.addFeatureFlagEvaluation('parent', 'parent-value'),
    ).thenThrow(StateError('RUM failed'));
    final client = api.getClient()..addHooks([hook]);

    expect(client.getBooleanValue('enabled-with-parent', false), isTrue);
    verify(
      () => rum.addFeatureFlagEvaluation('enabled-with-parent', true),
    ).called(1);
  });

  for (final (name, flagKey, expected) in [
    ('an error result', 'missing', false),
    ('an error with a variant', 'error-with-variant', false),
    ('an ERROR reason with a variant', 'error-reason', false),
    ('an incomplete DEFAULT result', 'runtime-default', false),
    ('a result without a variant', 'static', true),
  ]) {
    test('does not tag $name', () {
      final client = api.getClient()..addHooks([hook]);

      expect(client.getBooleanValue(flagKey, false), expected);
      verifyZeroInteractions(rum);
    });
  }

  for (final trackEvaluations in [true, false]) {
    test('${trackEvaluations ? 'tags' : 'does not tag'} a DatadogProvider '
        'evaluation with trackEvaluations: $trackEvaluations', () async {
      final configuration = DatadogFlagsConfiguration(
        datadogConfig: const DatadogFlagsConfig(
          clientToken: 'client-token',
          env: 'test',
          site: DatadogFlagsSite.us1,
        ),
        httpClient: MockClient(
          (request) async => request.url.path == '/precompute-assignments'
              ? http.Response(
                  jsonEncode({
                    'data': {
                      'attributes': {
                        'observeFullEvaluationData': true,
                        'flags': {
                          'enabled': {
                            'allocationKey': 'allocation-a',
                            'variationKey': 'on',
                            'variationType': 'boolean',
                            'variationValue': true,
                            'reason': 'TARGETING_MATCH',
                            'doLog': true,
                          },
                        },
                      },
                    },
                  }),
                  200,
                )
              : http.Response('{}', 202),
        ),
      );
      await api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: 'user-1'),
      );
      await api.setProviderForDomainAndWait(
        'datadog',
        DatadogProvider.fromConfiguration(
          configuration,
          trackEvaluations: trackEvaluations,
        ),
      );
      final client = api.getClient('datadog')..addHooks([hook]);

      expect(client.getBooleanValue('enabled', false), isTrue);
      if (trackEvaluations) {
        verify(() => rum.addFeatureFlagEvaluation('enabled', true)).called(1);
      } else {
        verifyZeroInteractions(rum);
      }
    });
  }

  test('does not tag an evaluation that a later after hook fails', () {
    api.addHooks([_ThrowingAfterHook()]);
    final client = api.getClient()..addHooks([hook]);

    expect(client.getBooleanValue('enabled', false), isFalse);
    verifyZeroInteractions(rum);
  });

  test(
    'does not tag an evaluation after an application hook shuts down',
    () async {
      final configuration = DatadogFlagsConfiguration(
        datadogConfig: const DatadogFlagsConfig(
          clientToken: 'client-token',
          env: 'test',
          site: DatadogFlagsSite.us1,
        ),
        httpClient: MockClient(
          (request) async => request.url.path == '/precompute-assignments'
              ? http.Response(
                  jsonEncode({
                    'data': {
                      'attributes': {
                        'observeFullEvaluationData': true,
                        'flags': {
                          'enabled': {
                            'allocationKey': 'allocation-a',
                            'variationKey': 'on',
                            'variationType': 'boolean',
                            'variationValue': true,
                            'reason': 'TARGETING_MATCH',
                            'doLog': true,
                          },
                        },
                      },
                    },
                  }),
                  200,
                )
              : http.Response('{}', 202),
        ),
      );
      final provider = DatadogProvider.fromConfiguration(configuration);
      await api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: 'user-1'),
      );
      await api.setProviderForDomainAndWait('datadog', provider);
      final client = api.getClient('datadog')
        ..addHooks([hook, _ShutdownAfterHook(provider)]);

      expect(client.getBooleanValue('enabled', false), isTrue);
      verifyZeroInteractions(rum);
    },
  );
}
