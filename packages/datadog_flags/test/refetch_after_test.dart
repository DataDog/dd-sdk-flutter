// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'dart:async';
import 'dart:convert';

import 'package:datadog_flags/datadog_flags.dart';
import 'package:datadog_flags/src/default_flags_client.dart';
import 'package:datadog_flags/src/flags_client.dart';
import 'package:datadog_flags/src/flags_log.dart';
import 'package:datadog_flags/src/flags_repository.dart';
import 'package:datadog_flags/src/flags_store.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:openfeature_dart_client_sdk/openfeature_dart_client_sdk.dart';
import 'package:openfeature_dart_client_sdk/openfeature_dart_client_sdk_experimental.dart'
    show createIsolatedOpenFeatureAPI;
import 'package:test/test.dart';

class _MockStore extends Mock implements DatadogFlagsStore {}

void main() {
  const datadogConfig = DatadogFlagsConfig(
    clientToken: 'test',
    env: 'test',
    site: DatadogFlagsSite.us1,
  );
  const userA = FlagsEvaluationContext(
    targetingKey: 'A',
    attributes: {'plan': 'pro'},
  );
  const refetchAfter = Duration(minutes: 5);
  final fetchedAt = DateTime.utc(2026, 12, 1, 12);

  late int requests;
  late http.Response Function() respond;
  late DateTime now;
  late DatadogFlagsStore store;

  http.Response assignments({bool value = true}) => http.Response(
    jsonEncode({
      'data': {
        'attributes': {
          'flags': {
            'flag': {
              'allocationKey': 'allocation-a',
              'variationKey': value ? 'on' : 'off',
              'variationType': 'boolean',
              'variationValue': value,
              'reason': 'TARGETING_MATCH',
              'doLog': true,
            },
          },
        },
      },
    }),
    200,
  );

  final httpClient = MockClient((request) async {
    if (request.url.path != '/precompute-assignments') {
      return http.Response('{}', 202);
    }
    requests += 1;
    return respond();
  });

  DatadogFlagsConfiguration configuration({
    Duration refetchAfter = refetchAfter,
    bool withStore = true,
    DatadogFlagsConfig flagsConfig = datadogConfig,
    Uri? customFlagsEndpoint,
    Map<String, String>? customFlagsHeaders,
  }) => DatadogFlagsConfiguration(
    datadogConfig: flagsConfig,
    customFlagsEndpoint: customFlagsEndpoint,
    customFlagsHeaders: customFlagsHeaders,
    httpClient: httpClient,
    store: withStore ? store : null,
    dateProvider: () => now,
    trackExposures: false,
    trackEvaluations: false,
    refetchAfter: refetchAfter,
  );

  Future<DefaultDatadogFlagsClient> enabledClient(
    DatadogFlagsConfiguration configuration,
  ) async {
    final flags = DatadogFlags();
    addTearDown(flags.disable);
    await flags.enable(configuration: configuration);
    return flags.sharedClient() as DefaultDatadogFlagsClient;
  }

  /// Stores assignments for [context] that were fetched at [fetchedAt].
  Future<void> fetchAndStore(
    FlagsEvaluationContext context, {
    Map<String, String>? customFlagsHeaders,
  }) async {
    final fetchedNow = now;
    now = fetchedAt;
    final client = await enabledClient(
      configuration(
        refetchAfter: Duration.zero,
        customFlagsHeaders: customFlagsHeaders,
      ),
    );
    await client.initialize(context);
    await client.shutdown();
    now = fetchedNow;
    requests = 0;
  }

  setUpAll(() {
    registerFallbackValue(
      FlagsData(
        flags: const {},
        context: FlagsEvaluationContext.empty,
        date: fetchedAt,
      ),
    );
  });

  setUp(() {
    requests = 0;
    respond = assignments;
    now = fetchedAt;
    store = InMemoryDatadogFlagsStore();
  });

  group('DatadogFlagsClient', () {
    test(
      'uses stored assignments within refetchAfter without a request',
      () async {
        await fetchAndStore(userA);
        now = fetchedAt.add(const Duration(minutes: 4));
        respond = () => assignments(value: false);

        final client = await enabledClient(configuration());
        await client.initialize(userA);

        expect(requests, 0);
        expect(client.status, DatadogFlagsClientStatus.ready);
        final details = client.getBooleanDetails(
          key: 'flag',
          defaultValue: false,
        );
        expect(details.value, isTrue);
        expect(details.reason, 'TARGETING_MATCH');
      },
    );

    test('uses its own assignments for the same context again', () async {
      final client = await enabledClient(configuration(withStore: false));
      await client.initialize(userA);
      now = fetchedAt.add(const Duration(minutes: 4));
      await client.initialize(userA);

      expect(requests, 1);
      expect(client.status, DatadogFlagsClientStatus.ready);
    });

    test('does not use its own assignments for other attributes', () async {
      final client = await enabledClient(configuration(withStore: false));
      await client.initialize(userA);
      now = fetchedAt.add(const Duration(minutes: 1));
      await client.initialize(
        const FlagsEvaluationContext(
          targetingKey: 'A',
          attributes: {'plan': 'free'},
        ),
      );

      expect(requests, 2);
    });

    final fetchCases =
        <String, ({Duration age, FlagsEvaluationContext context})>{
          'age equal to refetchAfter': (age: refetchAfter, context: userA),
          'age above refetchAfter': (
            age: const Duration(minutes: 6),
            context: userA,
          ),
          'fetch time in the future': (
            age: const Duration(minutes: -1),
            context: userA,
          ),
          'different targeting key': (
            age: const Duration(minutes: 1),
            context: const FlagsEvaluationContext(
              targetingKey: 'B',
              attributes: {'plan': 'pro'},
            ),
          ),
          'different attributes': (
            age: const Duration(minutes: 1),
            context: const FlagsEvaluationContext(
              targetingKey: 'A',
              attributes: {'plan': 'free'},
            ),
          ),
        };
    for (final MapEntry(key: name, value: (:age, :context))
        in fetchCases.entries) {
      test('requests assignments for $name', () async {
        await fetchAndStore(userA);
        now = fetchedAt.add(age);

        final client = await enabledClient(configuration());
        await client.initialize(context);

        expect(requests, 1);
        expect(client.status, DatadogFlagsClientStatus.ready);
      });
    }

    for (final value in [Duration.zero, const Duration(minutes: -5)]) {
      test('always requests assignments for refetchAfter $value', () async {
        await fetchAndStore(userA);
        now = fetchedAt.add(const Duration(seconds: 1));

        final client = await enabledClient(configuration(refetchAfter: value));
        await client.initialize(userA);
        await client.initialize(userA);

        expect(requests, 2);
      });
    }

    test('requests assignments when the store read times out', () async {
      final slowStore = _MockStore();
      when(
        () => slowStore.read(any()),
      ).thenAnswer((_) => Completer<FlagsData?>().future);
      when(() => slowStore.write(any(), any())).thenAnswer((_) async {});
      store = slowStore;

      final client = await enabledClient(configuration());
      await client.initialize(userA);

      expect(requests, 1);
    });

    test('requests assignments after a failed strict context switch', () async {
      const strictA = FlagsEvaluationContext(
        targetingKey: 'A',
        attributes: {strictContextSwitchingAttribute: true},
      );
      final client = await enabledClient(configuration());
      await client.initialize(strictA);
      now = fetchedAt.add(const Duration(minutes: 10));
      respond = () => http.Response('unavailable', 503);
      await client.initialize(strictA);
      expect(client.status, DatadogFlagsClientStatus.error);

      // The installed and stored assignments are 1 minute old again.
      now = fetchedAt.add(const Duration(minutes: 1));
      respond = assignments;
      await client.initialize(strictA);

      expect(requests, 3);
      expect(client.status, DatadogFlagsClientStatus.ready);
    });

    final requestChanges = <String, DatadogFlagsConfiguration Function()>{
      'customFlagsEndpoint': () => configuration(
        customFlagsEndpoint: Uri.parse(
          'https://proxy.example.com/precompute-assignments',
        ),
      ),
      'customFlagsHeaders': () =>
          configuration(customFlagsHeaders: {'X-Tenant': 'b'}),
      'applicationId': () => configuration(
        flagsConfig: const DatadogFlagsConfig(
          clientToken: 'test',
          env: 'test',
          site: DatadogFlagsSite.us1,
          applicationId: 'application-id',
        ),
      ),
    };
    for (final MapEntry(key: name, value: changed) in requestChanges.entries) {
      test('requests assignments after a change to $name', () async {
        await fetchAndStore(userA);
        now = fetchedAt.add(const Duration(minutes: 1));

        final client = await enabledClient(changed());
        await client.initialize(userA);

        expect(requests, 1);
      });
    }

    test('matches custom header names without case', () async {
      await fetchAndStore(userA, customFlagsHeaders: {'X-Tenant': 'a'});
      now = fetchedAt.add(const Duration(minutes: 1));

      final client = await enabledClient(
        configuration(customFlagsHeaders: {'x-tenant': 'a'}),
      );
      await client.initialize(userA);

      expect(requests, 0);
    });

    test('installs the targeting context of stored assignments', () async {
      await fetchAndStore(userA);
      final stored = await store.read(DatadogFlags.defaultClientName);
      await store.write(
        DatadogFlags.defaultClientName,
        FlagsData.fromJson({
          ...stored!.toJson(),
          'context': const FlagsEvaluationContext(
            targetingKey: 'A',
            attributes: {'plan': 'pro', strictContextSwitchingAttribute: false},
          ).toJson(),
        }),
      );
      now = fetchedAt.add(const Duration(minutes: 1));

      final client = await enabledClient(configuration());
      await client.initialize(userA);

      expect(requests, 0);
      expect(client.evaluationContext?.attributes, {'plan': 'pro'});
    });
  });

  group('DatadogProvider', () {
    Future<(OpenFeatureClient, List<ProviderEventType>, DatadogProvider)> start(
      DatadogFlagsConfiguration configuration,
    ) async {
      final api = createIsolatedOpenFeatureAPI();
      addTearDown(api.shutdown);
      final provider = DatadogProvider.fromConfiguration(configuration);
      final events = <ProviderEventType>[];
      provider.events.listen((event) => events.add(event.type));
      await api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: 'A', attributes: {'plan': 'pro'}),
      );
      await api.setProviderAndWait(provider);
      return (api.getClient(), events, provider);
    }

    test('initializes from recent stored assignments as ready', () async {
      await fetchAndStore(userA);
      now = fetchedAt.add(const Duration(minutes: 4));

      final (client, events, _) = await start(configuration());

      expect(requests, 0);
      expect(client.providerStatus, ProviderStatus.ready);
      expect(client.getBooleanValue('flag', false), isTrue);
      expect(events, [ProviderEventType.ready]);
    });

    test('reconciles the same context from the store', () async {
      final (client, events, provider) = await start(configuration());
      now = fetchedAt.add(const Duration(minutes: 1));

      await provider.onContextChanged(
        EvaluationContext(targetingKey: 'A', attributes: {'plan': 'pro'}),
        EvaluationContext(targetingKey: 'A', attributes: {'plan': 'pro'}),
      );

      expect(requests, 1);
      expect(client.getBooleanValue('flag', false), isTrue);
      expect(events, [
        ProviderEventType.ready,
        ProviderEventType.reconciling,
        ProviderEventType.contextChanged,
      ]);
    });

    test('requests assignments after a failed strict reconciliation', () async {
      final strictA = EvaluationContext(
        targetingKey: 'A',
        attributes: {strictContextSwitchingAttribute: true},
      );
      final provider = DatadogProvider.fromConfiguration(configuration());
      final api = createIsolatedOpenFeatureAPI();
      addTearDown(api.shutdown);
      await api.setEvaluationContextAndWait(strictA);
      await api.setProviderAndWait(provider);
      now = fetchedAt.add(const Duration(minutes: 10));
      respond = () => http.Response('unavailable', 503);
      await provider.onContextChanged(strictA, strictA);

      // The stored assignments are 1 minute old again.
      now = fetchedAt.add(const Duration(minutes: 1));
      respond = assignments;
      await provider.onContextChanged(strictA, strictA);

      expect(requests, 3);
    });

    test('refresh always requests assignments', () async {
      final (client, _, provider) = await start(configuration());
      now = fetchedAt.add(const Duration(minutes: 1));
      respond = () => assignments(value: false);

      await provider.refresh();

      expect(requests, 2);
      expect(client.getBooleanValue('flag', true), isFalse);
    });

    test('refresh before activation requests assignments', () async {
      respond = () => http.Response('unavailable', 503);
      final provider = DatadogProvider.fromConfiguration(configuration());
      final api = createIsolatedOpenFeatureAPI();
      addTearDown(api.shutdown);
      await api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: 'A', attributes: {'plan': 'pro'}),
      );
      await expectLater(api.setProviderAndWait(provider), throwsA(anything));
      respond = assignments;
      await fetchAndStore(userA);
      now = fetchedAt.add(const Duration(minutes: 1));
      respond = () => assignments(value: false);

      await provider.refresh();

      expect(requests, 1);
      expect(api.getClient().getBooleanValue('flag', true), isFalse);
    });
  });

  group('FlagsData', () {
    test('stores the fetch time as a UTC instant', () {
      final local = DateTime(2026, 12, 1, 12);
      final json = FlagsData(
        flags: const {},
        context: FlagsEvaluationContext.empty,
        date: local,
      ).toJson();

      expect(json['date'], endsWith('Z'));
      expect(FlagsData.fromJson(json).date.isAtSameMomentAs(local), isTrue);
    });
  });

  group('refetchAfter warnings', () {
    late List<String> printed;

    setUp(() {
      printed = [];
      final printLevel = FlagsLogger.printLevel;
      FlagsLogger.printLevel = FlagsLoggerLevel.warning;
      addTearDown(() => FlagsLogger.printLevel = printLevel);
    });

    Future<void> capturePrints(Future<void> Function() body) => runZoned(
      body,
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => printed.add(line),
      ),
    );

    test('DatadogFlags.enable warns for a negative value', () async {
      await capturePrints(
        () => enabledClient(
          configuration(refetchAfter: const Duration(seconds: -1)),
        ),
      );

      expect(printed, [contains('refetchAfter must not be negative')]);
    });

    test('DatadogProvider warns without a store', () async {
      await capturePrints(() async {
        final api = createIsolatedOpenFeatureAPI();
        addTearDown(api.shutdown);
        await api.setProviderAndWait(
          DatadogProvider.fromConfiguration(configuration(withStore: false)),
        );
      });

      expect(printed, [contains('refetchAfter has no effect')]);
    });
  });

  group('warnRefetchAfter', () {
    final cases =
        <
          String,
          ({DatadogFlagsConfiguration config, bool storeOnly, bool warns})
        >{
          'negative value': (
            config: const DatadogFlagsConfiguration(
              refetchAfter: Duration(seconds: -1),
            ),
            storeOnly: false,
            warns: true,
          ),
          'provider without a store': (
            config: const DatadogFlagsConfiguration(refetchAfter: refetchAfter),
            storeOnly: true,
            warns: true,
          ),
          'client without a store': (
            config: const DatadogFlagsConfiguration(refetchAfter: refetchAfter),
            storeOnly: false,
            warns: false,
          ),
          'provider with a store': (
            config: DatadogFlagsConfiguration(
              refetchAfter: refetchAfter,
              store: InMemoryDatadogFlagsStore(),
            ),
            storeOnly: true,
            warns: false,
          ),
          'default value': (
            config: const DatadogFlagsConfiguration(),
            storeOnly: true,
            warns: false,
          ),
        };
    for (final MapEntry(key: name, value: (:config, :storeOnly, :warns))
        in cases.entries) {
      test('${warns ? 'warns' : 'does not warn'} for $name', () {
        final messages = <String>[];
        warnRefetchAfter(
          config,
          usesStoreOnly: storeOnly,
          logger: FlagsLogger(
            log: (message, {name = '', level = 0, error}) =>
                messages.add(message),
          ),
        );
        expect(messages, warns ? hasLength(1) : isEmpty);
      });
    }
  });
}
