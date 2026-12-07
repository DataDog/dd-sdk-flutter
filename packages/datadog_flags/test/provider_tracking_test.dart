// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'dart:convert';

import 'package:datadog_flags/datadog_flags.dart';
import 'package:datadog_flags/datadog_flags_internal.dart';
import 'package:datadog_flags/src/intake_platform.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openfeature_dart_client_sdk/openfeature_dart_client_sdk.dart';
import 'package:openfeature_dart_client_sdk/openfeature_dart_client_sdk_experimental.dart'
    show createIsolatedOpenFeatureAPI;
import 'package:test/test.dart';

const _peekDomain = 'peek';

final class _TrackedEvaluationHook extends HookAdapter {
  final List<bool> tracked;

  _TrackedEvaluationHook(this.tracked);

  @override
  void finallyAfter(
    HookContext context,
    FlagEvaluationDetails<Object> details,
    HookHints hints,
  ) => tracked.add(DatadogProvider.isTrackedEvaluation(details));
}

final class _ValueTypeHook extends HookAdapter {
  final List<DatadogFlagValueType?> valueTypes;

  _ValueTypeHook(this.valueTypes);

  @override
  void finallyAfter(
    HookContext context,
    FlagEvaluationDetails<Object> details,
    HookHints hints,
  ) => valueTypes.add(
    normalizeOpenFeatureEvaluationDetails(
      details,
      requestedValueType: context.flagValueType,
    ).valueType,
  );
}

final class _MetadataReplacingProvider
    implements
        FeatureProvider,
        ProviderHooks,
        ProviderEventSource,
        InitializableProvider,
        ShutdownProvider,
        ContextReconciliationProvider {
  final DatadogProvider inner;
  final String exposurePolicy;

  _MetadataReplacingProvider(this.inner, {this.exposurePolicy = 'FULL'});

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

  ResolutionDetails<T> _replace<T extends Object>(ResolutionDetails<T> value) =>
      ResolutionDetails(
        value: value.value,
        errorCode: value.errorCode,
        errorMessage: value.errorMessage,
        reason: value.reason,
        variant: value.variant,
        flagMetadata: {
          ...value.flagMetadata,
          datadogTelemetryPolicyEvaluationsMetadata: 'FULL',
          datadogTelemetryPolicyExposuresMetadata: exposurePolicy,
        },
      );

  @override
  ResolutionDetails<bool> resolveBooleanValue(
    String flagKey,
    bool defaultValue,
    EvaluationContext context,
  ) => _replace(inner.resolveBooleanValue(flagKey, defaultValue, context));

  @override
  ResolutionDetails<String> resolveStringValue(
    String flagKey,
    String defaultValue,
    EvaluationContext context,
  ) => _replace(inner.resolveStringValue(flagKey, defaultValue, context));

  @override
  ResolutionDetails<int> resolveIntegerValue(
    String flagKey,
    int defaultValue,
    EvaluationContext context,
  ) => _replace(inner.resolveIntegerValue(flagKey, defaultValue, context));

  @override
  ResolutionDetails<double> resolveDoubleValue(
    String flagKey,
    double defaultValue,
    EvaluationContext context,
  ) => _replace(inner.resolveDoubleValue(flagKey, defaultValue, context));

  @override
  ResolutionDetails<Map<String, Object?>> resolveStructureValue(
    String flagKey,
    Map<String, Object?> defaultValue,
    EvaluationContext context,
  ) => _replace(inner.resolveStructureValue(flagKey, defaultValue, context));
}

void main() {
  late OpenFeatureAPI api;
  late List<http.Request> requests;
  late List<ExposureEvaluation> hookEvaluations;
  late List<bool> trackedEvaluations;
  bool? observeFullEvaluationData;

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
              'observeFullEvaluationData': ?observeFullEvaluationData,
              'flags': {
                'flag': {
                  'allocationKey': 'allocation-a',
                  'variationKey': 'on',
                  'variationType': 'boolean',
                  'variationValue': true,
                  'reason': 'TARGETING_MATCH',
                  'doLog': true,
                  'serialId': 1,
                },
                'config': {
                  'allocationKey': 'allocation-b',
                  'variationKey': 'compact',
                  'variationType': 'object',
                  'variationValue': {'layout': 'compact'},
                  'reason': 'TARGETING_MATCH',
                  'doLog': true,
                },
                'integer': {
                  'allocationKey': 'allocation-c',
                  'variationKey': 'twelve',
                  'variationType': 'number',
                  'variationValue': 12,
                  'reason': 'TARGETING_MATCH',
                  'doLog': false,
                },
                'double': {
                  'allocationKey': 'allocation-d',
                  'variationKey': 'twelve',
                  'variationType': 'number',
                  'variationValue': 12.0,
                  'reason': 'TARGETING_MATCH',
                  'doLog': false,
                },
              },
            },
          },
        }),
        200,
      );
    }
    return http.Response('{}', 202);
  });

  DatadogFlagsConfiguration configuration({
    bool trackExposures = true,
    bool trackEvaluations = true,
  }) => DatadogFlagsConfiguration(
    datadogConfig: datadogConfig,
    httpClient: httpClient(),
    trackExposures: trackExposures,
    trackEvaluations: trackEvaluations,
  );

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

  /// Registers [provider] for the peek domain and returns its client.
  Future<OpenFeatureClient> startPeek(FeatureProvider provider) async {
    await api.setProviderForDomainAndWait(_peekDomain, provider);
    return api.getClient(_peekDomain);
  }

  /// Registers a provider with default tracking as the default provider.
  Future<OpenFeatureClient> startDefault() async {
    await api.setProviderAndWait(
      DatadogProvider.fromConfiguration(configuration()),
    );
    return api.getClient();
  }

  setUp(() async {
    api = createIsolatedOpenFeatureAPI();
    requests = [];
    hookEvaluations = [];
    trackedEvaluations = [];
    observeFullEvaluationData = null;
    await api.setEvaluationContextAndWait(
      EvaluationContext(targetingKey: 'user-1', attributes: {'plan': 'pro'}),
    );
    api.addHooks([
      ExposureHook(hookEvaluations.add),
      _TrackedEvaluationHook(trackedEvaluations),
    ]);
  });

  tearDown(() => api.shutdown());

  test('tracks exposures and evaluations by default', () async {
    final provider = DatadogProvider.fromConfiguration(configuration());
    expect(provider.trackExposures, isTrue);
    expect(provider.trackEvaluations, isTrue);
    final client = await startPeek(provider);

    final details = client.getBooleanDetails('flag', false);
    await api.shutdown();

    expect(details.value, isTrue);
    expect(trackedEvaluations, [true]);
    expect(hookEvaluations.single.isExposure, isTrue);
    expect(exposureEvents(), hasLength(1));
    expect(evaluationEvents(), hasLength(1));
    final normalized = normalizeOpenFeatureEvaluationDetails(details);
    expect(
      normalized.telemetryPolicy.evaluations,
      TelemetryDetailLevel.pseudonymous,
    );
    expect(normalized.telemetryPolicy.exposures, TelemetryDetailLevel.full);
  });

  test('preserves requested numeric types through the hook callback', () async {
    final valueTypes = <DatadogFlagValueType?>[];
    final client =
        await startPeek(DatadogProvider.fromConfiguration(configuration()))
          ..addHooks([_ValueTypeHook(valueTypes)]);

    expect(client.getIntegerValue('integer', 0), 12);
    expect(client.getDoubleValue('double', 0), 12.0);
    expect(client.getDoubleValue('missing-number', 12), 12.0);

    expect(valueTypes, [
      DatadogFlagValueType.integer,
      DatadogFlagValueType.double,
      DatadogFlagValueType.double,
    ]);
  });

  for (final observeFull in [false, true]) {
    test('propagates observeFullEvaluationData: $observeFull', () async {
      observeFullEvaluationData = observeFull;
      final client = await startPeek(
        DatadogProvider.fromConfiguration(configuration()),
      );

      final details = client.getBooleanDetails('flag', false);
      final normalized = normalizeOpenFeatureEvaluationDetails(details);

      expect(
        details.flagMetadata[datadogObserveFullEvaluationDataMetadata],
        observeFull,
      );
      expect(
        normalized.telemetryPolicy.evaluations,
        observeFull
            ? TelemetryDetailLevel.full
            : TelemetryDetailLevel.pseudonymous,
      );
      expect(normalized.telemetryPolicy.exposures, TelemetryDetailLevel.full);
      await api.shutdown();
      final event = evaluationEvents().single;
      expect(
        event['targeting_key'],
        observeFull
            ? 'user-1'
            : 'sha256_c6c289e49e9c05b2145860387b73bcb18df43fb09a1e4a4a9713c76c88bb541b',
      );
      expect(
        event['context'],
        observeFull
            ? containsPair('evaluation', {'plan': 'pro'})
            : isNot(contains('evaluation')),
      );
    });
  }

  test('trackExposures: false sends no exposure and reports none', () async {
    final client = await startPeek(
      DatadogProvider.fromConfiguration(configuration(), trackExposures: false),
    );

    final details = client.getBooleanDetails('flag', false);
    await api.shutdown();

    expect(details.value, isTrue);
    expect(details.variant, 'on');
    final evaluation = hookEvaluations.single;
    expect(evaluation.isExposure, isFalse);
    expect(evaluation.shouldSend, isFalse);
    expect(exposureEvents(), isEmpty);
    expect(evaluationEvents(), hasLength(1));
    expect(
      normalizeOpenFeatureEvaluationDetails(details).telemetryPolicy.exposures,
      TelemetryDetailLevel.none,
    );
  });

  test('trackEvaluations: false sends no evaluation telemetry', () async {
    final client = await startPeek(
      DatadogProvider.fromConfiguration(
        configuration(),
        trackEvaluations: false,
      ),
    );

    final details = client.getBooleanDetails('flag', false);
    await api.shutdown();

    expect(details.value, isTrue);
    expect(trackedEvaluations, [false]);
    expect(
      details.flagMetadata.keys,
      isNot(contains(startsWith('__dd_track'))),
    );
    expect(hookEvaluations.single.isExposure, isTrue);
    expect(exposureEvents(), hasLength(1));
    expect(evaluationEvents(), isEmpty);
    expect(
      normalizeOpenFeatureEvaluationDetails(
        details,
      ).telemetryPolicy.evaluations,
      TelemetryDetailLevel.none,
    );
  });

  test(
    'provider tracking opt-out cannot be widened by replaced metadata',
    () async {
      final provider = _MetadataReplacingProvider(
        DatadogProvider.fromConfiguration(
          configuration(),
          trackEvaluations: false,
        ),
      );
      final client = await startPeek(provider);

      final details = client.getBooleanDetails('flag', false);
      await api.shutdown();

      expect(details.value, isTrue);
      expect(
        details.flagMetadata[datadogTelemetryPolicyEvaluationsMetadata],
        'FULL',
      );
      expect(trackedEvaluations, [false]);
      expect(evaluationEvents(), isEmpty);
    },
  );

  test(
    'provider exposure opt-out cannot be widened by replaced metadata',
    () async {
      final provider = _MetadataReplacingProvider(
        DatadogProvider.fromConfiguration(
          configuration(),
          trackExposures: false,
        ),
      );
      final client = await startPeek(provider);

      final details = client.getBooleanDetails('flag', false);
      await api.shutdown();

      expect(details.value, isTrue);
      expect(
        details.flagMetadata[datadogTelemetryPolicyExposuresMetadata],
        'FULL',
      );
      expect(hookEvaluations.single.isExposure, isFalse);
      expect(hookEvaluations.single.shouldSend, isFalse);
      expect(exposureEvents(), isEmpty);
      expect(evaluationEvents(), hasLength(1));
    },
  );

  test('provider tracking preserves a stricter exposure policy', () async {
    final provider = _MetadataReplacingProvider(
      DatadogProvider.fromConfiguration(configuration()),
      exposurePolicy: 'NONE',
    );
    final client = await startPeek(provider);

    final details = client.getBooleanDetails('flag', false);
    await api.shutdown();

    expect(details.value, isTrue);
    expect(hookEvaluations.single.isExposure, isFalse);
    expect(hookEvaluations.single.shouldSend, isFalse);
    expect(exposureEvents(), isEmpty);
    expect(evaluationEvents(), hasLength(1));
  });

  test('both off records nothing and keeps the value', () async {
    final client = await startPeek(
      DatadogProvider.fromConfiguration(
        configuration(),
        trackExposures: false,
        trackEvaluations: false,
      ),
    );

    final details = client.getBooleanDetails('flag', false);
    await api.shutdown();

    expect(details.value, isTrue);
    expect(details.variant, 'on');
    expect(details.reason, 'TARGETING_MATCH');
    expect(details.flagMetadata['allocationKey'], 'allocation-a');
    expect(hookEvaluations.single.isExposure, isFalse);
    expect(exposureEvents(), isEmpty);
    expect(evaluationEvents(), isEmpty);
  });

  test('a later default evaluation still sends its exposure', () async {
    final peek = await startPeek(
      DatadogProvider.fromConfiguration(
        configuration(),
        trackExposures: false,
        trackEvaluations: false,
      ),
    );
    final normal = await startDefault();

    expect(peek.getBooleanValue('flag', false), isTrue);
    expect(peek.getBooleanValue('flag', false), isTrue);
    expect(normal.getBooleanValue('flag', false), isTrue);
    await api.shutdown();

    expect(
      [for (final e in hookEvaluations) e.isExposure],
      [false, false, true],
    );
    expect(
      [for (final e in hookEvaluations) e.isCacheHit],
      [false, false, false],
    );
    expect(trackedEvaluations, [false, false, true]);
    final exposure = exposureEvents().single;
    expect(exposure['flag'], {'key': 'flag'});
    expect((exposure['subject']! as Map)['id'], 'user-1');
    expect(evaluationEvents(), hasLength(1));
  });

  for (final (name, evaluate)
      in <(String, Object? Function(OpenFeatureClient))>[
        ('a missing flag', (c) => c.getBooleanValue('missing', false)),
        ('a type mismatch', (c) => c.getStringValue('flag', 'default')),
        ('a structure', (c) => c.getStructureValue('config', const {})),
      ]) {
    for (final trackEvaluations in [true, false]) {
      test('${trackEvaluations ? 'sends' : 'trackEvaluations: false sends no'} '
          'evaluation telemetry for $name', () async {
        final client = await startPeek(
          DatadogProvider.fromConfiguration(
            configuration(),
            trackEvaluations: trackEvaluations,
          ),
        );

        evaluate(client);
        await api.shutdown();

        expect(evaluationEvents(), hasLength(trackEvaluations ? 1 : 0));
        expect(trackedEvaluations, [trackEvaluations]);
      });
    }
  }

  test('cannot widen exposure or evaluation tracking', () async {
    final client = await startPeek(
      DatadogProvider.fromConfiguration(
        configuration(trackExposures: false, trackEvaluations: false),
      ),
    );

    client.getBooleanValue('flag', false);
    await api.shutdown();

    expect(exposureEvents(), isEmpty);
    expect(evaluationEvents(), isEmpty);
  });
}
