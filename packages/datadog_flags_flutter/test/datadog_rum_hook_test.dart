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
        ),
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
    verify(() => rum.addFeatureFlagEvaluation('enabled', 'on')).called(1);
  });

  for (final (name, flagKey, expected) in [
    ('an error result', 'missing', false),
    ('an error with a variant', 'error-with-variant', false),
    ('an ERROR reason with a variant', 'error-reason', false),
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
        verify(() => rum.addFeatureFlagEvaluation('enabled', 'on')).called(1);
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

  for (final (optedOut, doLog) in [
    (false, false),
    (true, false),
    (false, true),
    (true, true),
  ]) {
    for (final type in ['boolean', 'string', 'integer', 'float', 'object']) {
      test('RUM hook: $type optedOut=$optedOut doLog=$doLog', () async {
        final sdk = _Sdk();
        final rum = _Rum();
        when(() => sdk.rum).thenReturn(rum);
        final api = createIsolatedOpenFeatureAPI();
        addTearDown(api.shutdown);
        final requested = Completer<void>();
        final responseReady = Completer<void>();
        var assignmentRequests = 0;
        final value = switch (type) {
          'boolean' => true,
          'string' => 'value',
          'integer' => 2,
          'float' => 2.5,
          _ => <String, Object?>{'enabled': true},
        };
        await api.setEvaluationContextAndWait(
          EvaluationContext(
            targetingKey: 'subject',
            attributes: {'dd_evaluation_telemetry_opt_out': optedOut},
          ),
        );
        await api.setProviderAndWait(
          DatadogProvider.fromConfiguration(
            DatadogFlagsConfiguration(
              datadogConfig: const DatadogFlagsConfig(
                clientToken: 'local-test-token',
                env: 'test',
                site: DatadogFlagsSite.us1,
              ),
              enableEvaluationTelemetryOptOutParameter: true,
              httpClient: MockClient((request) async {
                if (request.url.path.contains('precompute') &&
                    ++assignmentRequests == 2) {
                  requested.complete();
                  await responseReady.future;
                }
                return http.Response(
                  request.url.path.contains('precompute')
                      ? jsonEncode({
                          'data': {
                            'attributes': {
                              'flags': {
                                'flag': {
                                  'allocationKey': 'allocation',
                                  'variationKey': 'variant',
                                  'variationType': type,
                                  'variationValue': value,
                                  'reason': 'TARGETING_MATCH',
                                  'doLog': doLog,
                                },
                              },
                            },
                          },
                        })
                      : '{}',
                  200,
                );
              }),
            ),
          ),
        );
        final client = api.getClient()..addHooks([DatadogRumHook(sdk: sdk)]);
        FlagEvaluationDetails<Object> evaluate() => switch (type) {
          'boolean' => client.getBooleanDetails('flag', false),
          'string' => client.getStringDetails('flag', ''),
          'integer' => client.getIntegerDetails('flag', 0),
          'float' => client.getDoubleDetails('flag', 0),
          _ => client.getStructureDetails('flag', <String, Object?>{}),
        };
        final details = evaluate();
        expect(details.errorCode, isNull);
        expect(details.value, value);
        if (optedOut) {
          verifyNever(() => rum.addFeatureFlagEvaluation(any(), any()));
        } else {
          verify(
            () => rum.addFeatureFlagEvaluation('flag', 'variant'),
          ).called(1);
        }
        final reconciliation = api.setEvaluationContextAndWait(
          EvaluationContext(
            targetingKey: 'next-subject',
            attributes: {'dd_evaluation_telemetry_opt_out': !optedOut},
          ),
        );
        await requested.future;
        // A targeting-key change withholds assignments while the next subject
        // loads. Either subject's opt-out suppresses telemetry in the meantime.
        final pendingDetails = evaluate();
        expect(pendingDetails.errorCode, ErrorCode.providerNotReady);
        verifyNever(() => rum.addFeatureFlagEvaluation(any(), any()));
        responseReady.complete();
        await reconciliation;
        final nextDetails = evaluate();
        expect(nextDetails.errorCode, isNull);
        if (optedOut) {
          verify(
            () => rum.addFeatureFlagEvaluation('flag', 'variant'),
          ).called(1);
        } else {
          verifyNever(() => rum.addFeatureFlagEvaluation(any(), any()));
        }
      });
    }
  }
}
