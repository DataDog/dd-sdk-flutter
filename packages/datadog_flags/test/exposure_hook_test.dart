// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'dart:async';
import 'dart:convert';

import 'package:datadog_flags/datadog_flags.dart';
import 'package:datadog_flags/src/assignment.dart';
import 'package:datadog_flags/src/datadog_openfeature_provider.dart'
    show DatadogProviderTesting;
import 'package:datadog_flags/src/evaluation_details.dart';
import 'package:datadog_flags/src/exposure_hook.dart'
    show exposureHookWithLogger;
import 'package:datadog_flags/src/exposure_logger.dart';
import 'package:datadog_flags/src/extended_evaluation_details.dart';
import 'package:datadog_flags/src/flag_assignments_fetcher.dart';
import 'package:datadog_flags/src/flags_log.dart';
import 'package:datadog_flags/src/flags_runtime.dart';
import 'package:datadog_flags/src/intake_platform.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:openfeature_dart_client_sdk/openfeature_dart_client_sdk.dart';
import 'package:openfeature_dart_client_sdk/openfeature_dart_client_sdk_experimental.dart'
    show createIsolatedOpenFeatureAPI;
import 'package:test/test.dart';

class _MockLogger extends Mock implements FlagsLogger {}

class _MockHook extends Mock implements Hook {}

class _MockProvider extends Mock implements FeatureProvider, ProviderHooks {}

final class _EnvelopeProvider
    implements
        FeatureProvider,
        ProviderHooks,
        ProviderEventSource,
        InitializableProvider,
        ShutdownProvider,
        ContextReconciliationProvider {
  final DatadogProvider inner;
  final String envelope;

  _EnvelopeProvider(this.inner, this.envelope);

  @override
  ProviderMetadata get metadata => inner.metadata;

  @override
  List<Hook> get hooks => inner.hooks;

  @override
  Stream<ProviderEvent> get events => inner.events;

  @override
  Future<void> initialize(EvaluationContext context, {String? domain}) =>
      inner.initialize(context, domain: domain);

  @override
  Future<void> onContextChanged(
    EvaluationContext previousContext,
    EvaluationContext newContext,
  ) => inner.onContextChanged(previousContext, newContext);

  @override
  Future<void> shutdown() => inner.shutdown();

  ResolutionDetails<T> _attach<T extends Object>(ResolutionDetails<T> value) =>
      ResolutionDetails(
        value: value.value,
        errorCode: value.errorCode,
        errorMessage: value.errorMessage,
        reason: value.reason,
        variant: value.variant,
        flagMetadata: {
          ...value.flagMetadata,
          datadogExtendedEvaluationDetailsMetadata: envelope,
        },
      );

  @override
  ResolutionDetails<bool> resolveBooleanValue(
    String flagKey,
    bool defaultValue,
    EvaluationContext context,
  ) => _attach(inner.resolveBooleanValue(flagKey, defaultValue, context));

  @override
  ResolutionDetails<String> resolveStringValue(
    String flagKey,
    String defaultValue,
    EvaluationContext context,
  ) => _attach(inner.resolveStringValue(flagKey, defaultValue, context));

  @override
  ResolutionDetails<int> resolveIntegerValue(
    String flagKey,
    int defaultValue,
    EvaluationContext context,
  ) => _attach(inner.resolveIntegerValue(flagKey, defaultValue, context));

  @override
  ResolutionDetails<double> resolveDoubleValue(
    String flagKey,
    double defaultValue,
    EvaluationContext context,
  ) => _attach(inner.resolveDoubleValue(flagKey, defaultValue, context));

  @override
  ResolutionDetails<Map<String, Object?>> resolveStructureValue(
    String flagKey,
    Map<String, Object?> defaultValue,
    EvaluationContext context,
  ) => _attach(inner.resolveStructureValue(flagKey, defaultValue, context));
}

void main() {
  late OpenFeatureAPI api;
  late List<http.Request> requests;
  late Map<String, Object?> flags;
  late Map<String, Object?> flagEvaluationErrors;
  late List<ExposureEvaluation> evaluations;

  Map<String, Object?> feature(
    String key,
    Object value, [
    List<Object?> destinations = const ['HOOK'],
  ]) => {'key': key, 'value': value, 'destinations': destinations};

  final holdoutFeatures = [
    feature('holdout.key', 'holdout-1'),
    feature('holdout.assignment_group', 'status_quo'),
    feature('holdout.should_include_in_holdout_analysis', false),
    feature('exposure.only', 'e', ['EXPOSURE']),
    feature('evaluation.only', 3, ['EVALUATION']),
    feature('nowhere', 'n', ['FUTURE']),
    feature('holdout.key', 'duplicate', ['HOOK', 'EXPOSURE', 'EVALUATION']),
  ];

  Map<String, Object?> assignment({
    String variationKey = 'on',
    Object variationValue = true,
    String variationType = 'boolean',
    int serialId = 1,
    bool doLog = true,
    List<Object?>? features,
    List<Object?>? dependencyEvaluations,
  }) => {
    'allocationKey': 'allocation-a',
    'variationKey': variationKey,
    'variationType': variationType,
    'variationValue': variationValue,
    'reason': 'TARGETING_MATCH',
    'doLog': doLog,
    'serialId': serialId,
    'features': ?features,
    'dependencyEvaluations': ?dependencyEvaluations,
  };

  List<Map<String, Object?>> exposureEvents() => [
    for (final request in requests)
      if (request.url.path == '/api/v2/exposures')
        for (final line in request.body.split('\n'))
          if (line.isNotEmpty) jsonDecode(line) as Map<String, Object?>,
  ];

  List<Map<String, Object?>> evaluationEvents() => [
    for (final request in requests)
      if (request.url.path == '/api/v2/flagevaluation')
        for (final event
            in isWebFlagsIntake
                ? LineSplitter.split(request.body).map(jsonDecode)
                : (jsonDecode(request.body)
                          as Map<String, Object?>)['flagEvaluations']!
                      as List<Object?>)
          event! as Map<String, Object?>,
  ];

  const datadogConfig = DatadogFlagsConfig(
    clientToken: 'client-token',
    env: 'test',
    site: DatadogFlagsSite.us1,
  );

  http.Client httpClient() => MockClient((request) async {
    requests.add(request);
    if (request.url.path == '/precompute-assignments') {
      return http.Response(
        jsonEncode({
          'data': {
            'attributes': {
              'flags': flags,
              if (flagEvaluationErrors.isNotEmpty)
                'flagEvaluationErrors': flagEvaluationErrors,
            },
          },
        }),
        200,
      );
    }
    return http.Response('{}', 202);
  });

  Future<(OpenFeatureClient, DatadogProvider)> start({
    bool trackExposures = true,
    bool trackEvaluations = true,
    DateTime Function() dateProvider = DateTime.now,
    ExposureHook? hook,
    EvaluationContext? context,
    String? envelope,
  }) async {
    final provider = DatadogProvider.fromConfiguration(
      DatadogFlagsConfiguration(
        datadogConfig: datadogConfig,
        httpClient: httpClient(),
        trackExposures: trackExposures,
        trackEvaluations: trackEvaluations,
        dateProvider: dateProvider,
      ),
    );
    await api.setEvaluationContextAndWait(
      context ??
          EvaluationContext(
            targetingKey: 'user-1',
            attributes: {'plan': 'pro'},
          ),
    );
    await api.setProviderAndWait(
      envelope == null ? provider : _EnvelopeProvider(provider, envelope),
    );
    api.addHooks([hook ?? ExposureHook(evaluations.add)]);
    return (api.getClient(), provider);
  }

  setUpAll(() {
    registerFallbackValue(
      HookContext(
        flagKey: 'flag',
        defaultValue: false,
        flagValueType: FlagValueType.boolean,
        clientMetadata: const ClientMetadata(),
        providerMetadata: const ProviderMetadata(name: 'fallback'),
        evaluationContext: EvaluationContext.empty,
      ),
    );
    registerFallbackValue(
      FlagEvaluationDetails<Object>(flagKey: 'flag', value: false),
    );
    registerFallbackValue(HookHints());
    registerFallbackValue(EvaluationContext.empty);
  });

  Hook afterHook(void Function(HookContext context) after) {
    final hook = _MockHook();
    when(() => hook.after(any(), any(), any())).thenAnswer(
      (invocation) =>
          after(invocation.positionalArguments.first as HookContext),
    );
    return hook;
  }

  Hook throwingAfterHook() =>
      afterHook((_) => throw StateError('after hook failed'));

  Hook nestedEvaluationHook(OpenFeatureClient client) {
    var nested = false;
    return afterHook((context) {
      if (nested) return;
      nested = true;
      client.getBooleanValue(context.flagKey, false);
    });
  }

  FeatureProvider otherProvider([String name = 'Other']) {
    final provider = _MockProvider();
    when(() => provider.metadata).thenReturn(ProviderMetadata(name: name));
    when(() => provider.hooks).thenReturn(const []);
    when(
      () => provider.resolveBooleanValue(any(), any(), any()),
    ).thenReturn(ResolutionDetails(value: true, variant: 'on'));
    return provider;
  }

  FeatureProvider wrappingProvider(
    DatadogProvider delegate, {
    required bool forwardHooks,
    required bool forwardMetadata,
  }) {
    final provider = _MockProvider();
    when(() => provider.metadata).thenReturn(
      forwardMetadata
          ? delegate.metadata
          : const ProviderMetadata(name: 'Wrapper'),
    );
    when(
      () => provider.hooks,
    ).thenReturn(forwardHooks ? delegate.hooks : const []);
    when(() => provider.resolveBooleanValue(any(), any(), any())).thenAnswer(
      (invocation) => delegate.resolveBooleanValue(
        invocation.positionalArguments[0] as String,
        invocation.positionalArguments[1] as bool,
        invocation.positionalArguments[2] as EvaluationContext,
      ),
    );
    return provider;
  }

  setUp(() {
    api = createIsolatedOpenFeatureAPI();
    requests = [];
    evaluations = [];
    flagEvaluationErrors = {};
    flags = {
      'flag': assignment(features: holdoutFeatures),
      'plain': assignment(),
      'silent': assignment(doLog: false),
    };
  });

  tearDown(() => api.shutdown());

  test(
    'produces ordered dependency telemetry and keeps BYOL root-only',
    () async {
      flags = {
        'flag': assignment(
          dependencyEvaluations: [
            {'flagKey': 'parent-a', 'isPresentInAssignment': true},
            {'flagKey': 'parent-b', 'isPresentInAssignment': false},
          ],
        ),
        'parent-a': assignment(
          variationKey: 'a',
          serialId: 9007199254740992,
          features: [
            feature('parent.exposure', 'yes', ['EXPOSURE']),
          ],
        ),
        'parent-b': assignment(variationKey: 'b', serialId: 11),
      };
      final (client, _) = await start();

      final details = client.getBooleanDetails('flag', false);
      await api.shutdown();

      expect(details.value, isTrue);
      expect(evaluations, hasLength(1));
      expect(evaluations.single.flagKey, 'flag');
      final evaluatedKeys = [
        for (final event in evaluationEvents())
          ((event['flag'] as Map)['key'] as String),
      ];
      expect(evaluatedKeys, ['parent-a', 'parent-b', 'flag']);
      final exposedKeys = [
        for (final event in exposureEvents())
          ((event['flag'] as Map)['key'] as String),
      ];
      expect(exposedKeys, ['parent-a', 'flag']);
      if (!isWebFlagsIntake) {
        expect(exposureEvents().first['serial_id'], 9007199254740992);
      } else {
        expect(exposureEvents().first, isNot(contains('serial_id')));
      }
      expect(exposureEvents().first['features'], {'parent.exposure': 'yes'});
    },
  );

  for (final MapEntry(:key, :value) in {
    'FLAG_NOT_FOUND': ErrorCode.flagNotFound,
    'TYPE_MISMATCH': ErrorCode.typeMismatch,
  }.entries) {
    test('preserves the service root error code $key', () async {
      flagEvaluationErrors = {
        'flag': {'reason': 'ERROR', 'errorCode': key},
      };
      final (client, _) = await start();

      final details = client.getBooleanDetails('flag', false);
      await api.shutdown();

      expect(details.errorCode, value);
      expect((evaluationEvents().single['error'] as Map)['message'], key);
    });
  }

  test(
    'root failure keeps ordered parent evaluations but suppresses exposures',
    () async {
      flags = {'parent-a': assignment(variationKey: 'a', serialId: 10)};
      flagEvaluationErrors = {
        'flag': {
          'reason': 'ERROR',
          'errorCode': 'GENERAL',
          'errorMessage': 'safe',
          'dependencyEvaluations': [
            {'flagKey': 'parent-a', 'isPresentInAssignment': true},
            {
              'flagKey': 'missing',
              'reason': 'ERROR',
              'errorCode': 'FLAG_NOT_FOUND',
            },
          ],
        },
      };
      final (client, _) = await start();

      final details = client.getBooleanDetails('flag', false);
      await api.shutdown();

      expect(details.errorCode, ErrorCode.general);
      expect(details.errorMessage, 'safe');
      expect(evaluations, hasLength(1));
      expect(evaluations.single.flagKey, 'flag');
      final evaluatedKeys = [
        for (final event in evaluationEvents())
          ((event['flag'] as Map)['key'] as String),
      ];
      expect(evaluatedKeys, ['parent-a', 'missing', 'flag']);
      expect(exposureEvents(), isEmpty);
    },
  );

  test('puts only HOOK features under the public metadata prefix', () async {
    final (client, _) = await start();

    final details = client.getBooleanDetails('flag', false);

    expect(details.value, isTrue);
    expect(
      Map.fromEntries(
        details.flagMetadata.entries.where(
          (entry) => entry.key.contains('feature.'),
        ),
      ),
      {
        '__dd_feature.holdout.key': 'holdout-1',
        '__dd_feature.holdout.assignment_group': 'status_quo',
        '__dd_feature.holdout.should_include_in_holdout_analysis': false,
        '__dd_exposure_feature.exposure.only': 'e',
        '__dd_evaluation_feature.evaluation.only': 3.0,
      },
    );
    expect(evaluations.single.features, {
      'holdout.key': 'holdout-1',
      'holdout.assignment_group': 'status_quo',
      'holdout.should_include_in_holdout_analysis': false,
    });
  });

  test('adds no feature metadata for a split without features', () async {
    final (client, _) = await start();

    final details = client.getBooleanDetails('plain', false);

    expect(details.flagMetadata, {
      '__dd_eval_timestamp_ms': isA<int>(),
      '__dd_observe_full_evaluation_data': false,
      'allocationKey': 'allocation-a',
      'doLog': true,
      'variationType': 'boolean',
      '__dd_allocation_key': 'allocation-a',
      '__dd_do_log': true,
      '__dd_evaluation_reason': 'TARGETING_MATCH',
      '__dd_split_serial_id': 1,
      '__dd_exposure_cache_hit': false,
    });
    expect(evaluations.single.features, isEmpty);
  });

  test('passes the evaluation to the callback', () async {
    final (client, _) = await start();

    client.getBooleanValue('flag', false);

    final evaluation = evaluations.single;
    expect(evaluation.flagKey, 'flag');
    expect(evaluation.variant, 'on');
    expect(evaluation.allocationKey, 'allocation-a');
    expect(evaluation.targetingKey, 'user-1');
    expect(evaluation.evaluationContext.attributes, {'plan': 'pro'});
    expect(evaluation.isExposure, isTrue);
    expect(evaluation.isCacheHit, isFalse);
    expect(evaluation.shouldSend, isTrue);
  });

  test(
    'provider hooks process envelope parents before the root internally',
    () async {
      final envelope = encodeExtendedEvaluationDetailsWire(
        const ExtendedEvaluationDetailsWire(
          parentEvaluations: [
            ParentEvaluationDetailsWire(
              flagKey: 'parent',
              value: true,
              valueType: DatadogFlagValueType.boolean,
              variant: 'parent-on',
              reason: 'TARGETING_MATCH',
              allocationKey: 'parent-allocation',
              serialId: 2,
              doLog: true,
              isPresentInAssignment: true,
              exposureCacheHit: false,
            ),
          ],
        ),
      )!;
      final (client, _) = await start(envelope: envelope);

      client.getBooleanValue('plain', false);
      await api.shutdown();

      expect(
        [
          for (final event in evaluationEvents())
            (event['flag']! as Map)['key'],
        ],
        ['parent', 'plain'],
      );
      expect(
        [for (final event in exposureEvents()) (event['flag']! as Map)['key']],
        ['parent', 'plain'],
      );
      expect(evaluations, hasLength(1));
      expect(evaluations.single.flagKey, 'plain');
    },
  );

  for (final key in [null, '']) {
    test('reports the targeting key ${key == null ? 'null' : '""'} '
        'as given', () async {
      final (client, _) = await start(
        context: EvaluationContext(targetingKey: key),
      );

      client.getBooleanValue('flag', false);

      expect(evaluations.single.targetingKey, key);
    });
  }

  test('reports a repeat as a cache hit and sends it once', () async {
    final (client, _) = await start();

    client.getBooleanValue('flag', false);
    client.getBooleanValue('flag', false);
    await api.shutdown();

    expect([for (final e in evaluations) e.isCacheHit], [false, true]);
    expect([for (final e in evaluations) e.shouldSend], [true, false]);
    expect(exposureEvents(), hasLength(1));
  });

  final changes = <String, Map<String, Object?>>{
    'variant': assignment(variationKey: 'off', variationValue: false),
    'serial ID': assignment(serialId: 2),
  };
  for (final MapEntry(key: name, value: changed) in changes.entries) {
    test('reports a $name change as a new exposure', () async {
      final (client, provider) = await start();

      client.getBooleanValue('plain', false);
      flags = {'plain': changed};
      await provider.refresh();
      client.getBooleanValue('plain', false);
      await api.shutdown();

      expect([for (final e in evaluations) e.shouldSend], [true, true]);
      expect(exposureEvents(), hasLength(2));
    });
  }

  test('a change in features only is a cache hit', () async {
    final (client, provider) = await start();

    client.getBooleanValue('flag', false);
    flags = {
      'flag': assignment(
        features: [
          feature('holdout.key', 'holdout-2', ['HOOK', 'EXPOSURE']),
        ],
      ),
    };
    await provider.refresh();
    client.getBooleanValue('flag', false);
    await api.shutdown();

    expect([for (final e in evaluations) e.isCacheHit], [false, true]);
    expect(exposureEvents(), hasLength(1));
  });

  final frameCases =
      <String, void Function(OpenFeatureClient, DatadogProvider)>{
        'a success': (client, _) => client.getBooleanValue('flag', false),
        'a type mismatch': (client, _) =>
            client.getStringValue('flag', 'default'),
        'a failing after hook with a nested evaluation': (client, _) =>
            client.getBooleanValue(
              'plain',
              false,
              options: EvaluationOptions(
                hooks: [throwingAfterHook(), nestedEvaluationHook(client)],
              ),
            ),
        'a direct provider call': (_, provider) => provider.resolveBooleanValue(
          'plain',
          false,
          EvaluationContext.empty,
        ),
      };
  for (final MapEntry(key: name, value: evaluate) in frameCases.entries) {
    test('closes the exposure frame after $name', () async {
      final (client, provider) = await start();

      evaluate(client, provider);

      expect(provider.openExposureFrames, 0);
    });
  }

  test(
    'passes HOOK features of an allocation with exposure logging turned off',
    () async {
      flags = {'silent': assignment(doLog: false, features: holdoutFeatures)};
      final (client, _) = await start();

      client.getBooleanValue('silent', false);
      await api.shutdown();

      expect(evaluations.single.isExposure, isFalse);
      expect(evaluations.single.features, {
        'holdout.key': 'holdout-1',
        'holdout.assignment_group': 'status_quo',
        'holdout.should_include_in_holdout_analysis': false,
      });
      expect(exposureEvents(), isEmpty);
    },
  );

  final typedCases =
      <String, (String, Object, void Function(OpenFeatureClient))>{
        'boolean': (
          'boolean',
          true,
          (client) => client.getBooleanValue('typed', false),
        ),
        'string': (
          'string',
          'value',
          (client) => client.getStringValue('typed', 'default'),
        ),
        'integer': (
          'integer',
          42,
          (client) => client.getIntegerValue('typed', 0),
        ),
        'double': ('float', 4.2, (client) => client.getDoubleValue('typed', 0)),
        'structure': (
          'object',
          {'value': true},
          (client) => client.getStructureValue('typed', <String, Object?>{}),
        ),
      };
  for (final MapEntry(key: name, value: (type, value, evaluate))
      in typedCases.entries) {
    test('records one exposure for a $name flag', () async {
      flags = {
        'typed': assignment(
          variationType: type,
          variationValue: value,
          features: holdoutFeatures,
        ),
      };
      final (client, provider) = await start();

      evaluate(client);
      evaluate(client);
      await api.shutdown();

      expect([for (final e in evaluations) e.isCacheHit], [false, true]);
      expect([for (final e in evaluations) e.shouldSend], [true, false]);
      expect(evaluations.first.features['holdout.key'], 'holdout-1');
      expect(exposureEvents(), hasLength(1));
      expect(provider.openExposureFrames, 0);
    });
  }

  test('error rows omit EVALUATION features', () async {
    final (client, _) = await start();

    client.getStringValue('flag', 'default');
    client.getBooleanValue('flag', false);
    await api.shutdown();

    final events = evaluationEvents();
    expect(events, hasLength(2));
    expect(
      events
          .singleWhere((event) => event['error'] != null)
          .containsKey('features'),
      isFalse,
    );
    expect(events.singleWhere((event) => event['error'] == null)['features'], {
      'evaluation.only': 3.0,
    });
  });

  test('a failing finallyAfter hook keeps the exposure', () async {
    final (client, _) = await start();
    final finallyHook = _MockHook();
    when(
      () => finallyHook.finallyAfter(any(), any(), any()),
    ).thenThrow(StateError('finally hook failed'));

    expect(
      client.getBooleanValue(
        'plain',
        false,
        options: EvaluationOptions(hooks: [finallyHook]),
      ),
      isTrue,
    );
    await api.shutdown();

    expect(evaluations.single.shouldSend, isTrue);
    expect(exposureEvents(), hasLength(1));
  });

  test('compares with the most recent exposure only', () async {
    final (client, provider) = await start();
    final on = flags['plain'];

    client.getBooleanValue('plain', false);
    flags = {'plain': assignment(variationKey: 'off', variationValue: false)};
    await provider.refresh();
    client.getBooleanValue('plain', false);
    flags = {'plain': on};
    await provider.refresh();
    client.getBooleanValue('plain', false);
    await api.shutdown();

    expect([for (final e in evaluations) e.isCacheHit], [false, false, false]);
    expect(exposureEvents(), hasLength(3));
  });

  test('does not report an allocation without exposure logging', () async {
    final (client, _) = await start();

    client.getBooleanValue('silent', false);
    await api.shutdown();

    expect(evaluations.single.isExposure, isFalse);
    expect(evaluations.single.shouldSend, isFalse);
    expect(exposureEvents(), isEmpty);
  });

  test('a type mismatch sends and records nothing', () async {
    final (client, _) = await start();

    expect(client.getStringValue('plain', 'default'), 'default');
    client.getBooleanValue('plain', false);
    await api.shutdown();

    expect([for (final e in evaluations) e.isExposure], [false, true]);
    expect(evaluations.last.isCacheHit, isFalse);
    expect(exposureEvents(), hasLength(1));
    final events = evaluationEvents();
    expect(events, hasLength(2));
    expect(events.where((event) => event['error'] != null), hasLength(1));
  });

  test('a failing after hook sends and records nothing', () async {
    final (client, _) = await start();

    expect(
      client.getBooleanValue(
        'plain',
        false,
        options: EvaluationOptions(hooks: [throwingAfterHook()]),
      ),
      isFalse,
    );
    client.getBooleanValue('plain', false);
    await api.shutdown();

    expect([for (final e in evaluations) e.isExposure], [false, true]);
    expect(evaluations.last.isCacheHit, isFalse);
    expect(exposureEvents(), hasLength(1));
    final events = evaluationEvents();
    expect(events, hasLength(2));
    expect(events.where((event) => event['error'] != null), hasLength(1));
  });

  test('shutdown from an after hook sends and records nothing', () async {
    final (client, provider) = await start();

    expect(
      client.getBooleanValue(
        'plain',
        false,
        options: EvaluationOptions(
          hooks: [afterHook((_) => unawaited(provider.shutdown()))],
        ),
      ),
      isTrue,
    );
    await api.shutdown();

    expect(evaluations.single.isExposure, isFalse);
    expect(evaluations.single.shouldSend, isFalse);
    expect(exposureEvents(), isEmpty);
    expect(evaluationEvents(), isEmpty);
  });

  test('a direct provider call records no exposure', () async {
    final (client, provider) = await start();

    provider.resolveBooleanValue('plain', false, EvaluationContext.empty);
    client.getBooleanValue('plain', false);
    await api.shutdown();

    expect(evaluations.single.shouldSend, isTrue);
    expect(exposureEvents(), hasLength(1));
  });

  test(
    'a direct provider call inside a hook keeps the outer exposure',
    () async {
      final (client, provider) = await start();

      client.getBooleanValue(
        'flag',
        false,
        options: EvaluationOptions(
          hooks: [
            afterHook(
              (_) => provider.resolveBooleanValue(
                'plain',
                false,
                EvaluationContext.empty,
              ),
            ),
          ],
        ),
      );
      await api.shutdown();

      expect(evaluations.single.flagKey, 'flag');
      expect(evaluations.single.shouldSend, isTrue);
      expect(
        [for (final event in exposureEvents()) (event['flag']! as Map)['key']],
        ['flag'],
      );
    },
  );

  test('admits nested evaluation-time cache misses independently', () async {
    final (client, _) = await start();
    final nested = nestedEvaluationHook(client);

    client.getBooleanValue(
      'plain',
      false,
      options: EvaluationOptions(hooks: [nested]),
    );
    await api.shutdown();

    expect([for (final e in evaluations) e.shouldSend], [true, true]);
    expect(exposureEvents(), hasLength(2));
  });

  test(
    'with trackExposures off, sends nothing but keeps the verdicts',
    () async {
      final (client, _) = await start(trackExposures: false);

      client.getBooleanValue('flag', false);
      client.getBooleanValue('flag', false);
      await api.shutdown();

      expect([for (final e in evaluations) e.shouldSend], [true, false]);
      expect([for (final e in evaluations) e.isCacheHit], [false, true]);
      expect(exposureEvents(), isEmpty);
    },
  );

  test('a failing callback does not affect the evaluation', () async {
    final logger = _MockLogger();
    final (client, _) = await start(
      hook: exposureHookWithLogger((_) => throw StateError('boom'), logger),
    );

    expect(client.getBooleanValue('flag', false), isTrue);
    final details = client.getBooleanDetails('flag', false);
    await api.shutdown();

    expect(details.value, isTrue);
    expect(details.errorCode, isNull);
    expect(exposureEvents(), hasLength(1));
    verify(() => logger.warning(any(), error: any(named: 'error'))).called(1);
    verify(() => logger.debug(any(), error: any(named: 'error'))).called(1);
  });

  test('a failing logger does not affect the evaluation', () async {
    final logger = _MockLogger();
    when(
      () => logger.warning(any(), error: any(named: 'error')),
    ).thenThrow(StateError('logger failed'));
    final (client, _) = await start(
      hook: exposureHookWithLogger((_) => throw StateError('boom'), logger),
    );

    expect(client.getBooleanDetails('flag', false).errorCode, isNull);
  });

  test('contains a failure of its own logging', () {
    final logger = _MockLogger();
    when(
      () => logger.warning(any(), error: any(named: 'error')),
    ).thenThrow(StateError('logger failed'));
    final hook = exposureHookWithLogger(
      (_) => throw StateError('boom'),
      logger,
    );

    expect(
      () => hook.finallyAfter(
        HookContext(
          flagKey: 'flag',
          defaultValue: false,
          flagValueType: FlagValueType.boolean,
          clientMetadata: const ClientMetadata(),
          providerMetadata: const ProviderMetadata(name: 'datadog'),
          evaluationContext: EvaluationContext.empty,
        ),
        FlagEvaluationDetails(flagKey: 'flag', value: true),
        HookHints(),
      ),
      returnsNormally,
    );
  });

  test(
    'reports a non-exposure and warns for a wrapper without the Datadog hooks',
    () async {
      final logger = _MockLogger();
      final (_, provider) = await start();
      await api.setProviderForDomainAndWait(
        'wrapped',
        wrappingProvider(provider, forwardHooks: false, forwardMetadata: true),
      );
      final wrapped = <ExposureEvaluation>[];
      api.addHooks([exposureHookWithLogger(wrapped.add, logger)]);

      api.getClient('wrapped').getBooleanValue('plain', false);
      api.getClient('wrapped').getBooleanValue('plain', false);
      await api.shutdown();

      expect([for (final e in wrapped) e.isExposure], [false, false]);
      verify(() => logger.warning(any())).called(1);
      expect(exposureEvents(), isEmpty);
    },
  );

  test('logs nothing for Datadog evaluations without an exposure', () async {
    final logger = _MockLogger();
    final (client, _) = await start(
      hook: exposureHookWithLogger(evaluations.add, logger),
    );

    client.getBooleanValue('silent', false);
    client.getStringValue('plain', 'default');

    expect([for (final e in evaluations) e.isExposure], [false, false]);
    verifyNever(() => logger.warning(any()));
  });

  test('skips the callback for a wrapper with its own metadata', () async {
    final (_, provider) = await start();
    await api.setProviderForDomainAndWait(
      'wrapped',
      wrappingProvider(provider, forwardHooks: true, forwardMetadata: false),
    );

    api.getClient('wrapped').getBooleanValue('plain', false);
    await api.shutdown();

    expect(evaluations, isEmpty);
    expect(exposureEvents(), hasLength(1));
  });

  test('warns once for each other provider, up to eight', () async {
    final logger = _MockLogger();
    api.addHooks([exposureHookWithLogger(evaluations.add, logger)]);
    for (var i = 0; i < 9; i++) {
      await api.setProviderForDomainAndWait(
        'other-$i',
        otherProvider('Other $i'),
      );
      api.getClient('other-$i').getBooleanValue('flag', false);
      api.getClient('other-$i').getBooleanValue('flag', false);
    }

    verify(() => logger.warning(any())).called(8);
  });

  test('skips evaluations from other providers', () async {
    final logger = _MockLogger();
    await api.setProviderForDomainAndWait('other', otherProvider());
    api.addHooks([exposureHookWithLogger(evaluations.add, logger)]);

    api.getClient('other').getBooleanValue('flag', false);
    api.getClient('other').getBooleanValue('flag', false);

    expect(evaluations, isEmpty);
    verify(() => logger.warning(any())).called(1);
  });

  test('adds EXPOSURE features to the exposure event only', () async {
    final (client, _) = await start();

    client.getBooleanValue('flag', false);
    client.getBooleanValue('plain', false);
    await api.shutdown();

    final events = {
      for (final event in exposureEvents())
        (event['flag']! as Map)['key']: event,
    };
    expect(events['flag']!['features'], {'exposure.only': 'e'});
    expect(events['plain']!.containsKey('features'), isFalse);
  });

  test('splits evaluation counts by EVALUATION features', () async {
    final (client, provider) = await start();

    client.getBooleanValue('flag', false);
    client.getBooleanValue('flag', false);
    flags = {
      'flag': assignment(
        features: [
          feature('evaluation.only', 4, ['EVALUATION']),
        ],
      ),
    };
    await provider.refresh();
    client.getBooleanValue('flag', false);
    await api.shutdown();

    final rows = [
      for (final event in evaluationEvents())
        {'features': event['features'], 'count': event['evaluation_count']},
    ];
    expect(
      rows,
      unorderedEquals([
        {
          'features': {'evaluation.only': 3.0},
          'count': 2,
        },
        {
          'features': {'evaluation.only': 4.0},
          'count': 1,
        },
      ]),
    );
  });

  group('DatadogFlagsClient', () {
    late DatadogFlagsClient client;

    setUp(() async {
      final owner = DatadogFlags();
      addTearDown(owner.disable);
      await owner.enable(
        configuration: DatadogFlagsConfiguration(
          datadogConfig: datadogConfig,
          httpClient: httpClient(),
        ),
      );
      client = owner.sharedClient();
      await client.initialize(
        const FlagsEvaluationContext(targetingKey: 'user-1'),
      );
    });

    test('puts features in metadata and records the exposure', () async {
      final details = client.getBooleanDetails(
        key: 'flag',
        defaultValue: false,
      );
      client.getBooleanDetails(key: 'flag', defaultValue: false);
      await client.shutdown();

      expect(details.flagMetadata, {
        '__dd_eval_timestamp_ms': isA<int>(),
        '__dd_observe_full_evaluation_data': false,
        'allocationKey': 'allocation-a',
        'doLog': true,
        'variationType': 'boolean',
        '__dd_allocation_key': 'allocation-a',
        '__dd_do_log': true,
        '__dd_evaluation_reason': 'TARGETING_MATCH',
        '__dd_split_serial_id': 1,
        '__dd_exposure_cache_hit': false,
        '__dd_feature.holdout.key': 'holdout-1',
        '__dd_feature.holdout.assignment_group': 'status_quo',
        '__dd_feature.holdout.should_include_in_holdout_analysis': false,
        '__dd_exposure_feature.exposure.only': 'e',
        '__dd_evaluation_feature.evaluation.only': 3.0,
      });
      expect(exposureEvents(), hasLength(1));
      final evaluation = evaluationEvents().single;
      expect(evaluation['evaluation_count'], 2);
      expect(
        evaluation['targeting_key'],
        'sha256_c6c289e49e9c05b2145860387b73bcb18df43fb09a1e4a4a9713c76c88bb541b',
      );
      expect(evaluation['context'], isNot(contains('evaluation')));
    });
  });

  group('ExposureLogger', () {
    final flagAssignment = FlagAssignment.fromJson(assignment());
    const subject = FlagsEvaluationContext(targetingKey: 'user-1');

    for (final trackExposures in [true, false]) {
      test('records the cache with trackExposures $trackExposures', () async {
        final logger = ExposureLogger(
          FlagsRuntime(
            configuration: DatadogFlagsConfiguration(
              trackExposures: trackExposures,
            ),
            datadogConfig: datadogConfig,
            httpClient: httpClient(),
          ),
        );

        bool log() => logger.logExposure(
          flagKey: 'plain',
          assignment: flagAssignment,
          evaluationContext: subject,
        );

        expect(log(), isFalse);
        expect(log(), isTrue);
        await logger.shutdown();
        expect(exposureEvents(), hasLength(trackExposures ? 1 : 0));
      });
    }
  });

  test('the fetcher warns once for each unknown destination', () async {
    final logger = _MockLogger();
    flags = {
      'flag': assignment(features: holdoutFeatures),
      'other': assignment(
        features: [
          feature('a', 'v', ['FUTURE', 'LATER']),
        ],
      ),
    };
    final fetcher = FlagAssignmentsFetcher(
      datadogConfig: datadogConfig,
      configuration: const DatadogFlagsConfiguration(),
      httpClient: httpClient(),
      logger: logger,
    );

    await fetcher.fetch(const FlagsEvaluationContext(targetingKey: 'user-1'));
    await fetcher.fetch(const FlagsEvaluationContext(targetingKey: 'user-1'));

    final messages = verify(
      () => logger.warning(captureAny()),
    ).captured.cast<String>();
    expect(messages, hasLength(2));
    expect(messages.join(), allOf(contains('"FUTURE"'), contains('"LATER"')));
  });
}
