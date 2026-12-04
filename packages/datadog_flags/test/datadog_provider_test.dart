// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'dart:async';
import 'dart:convert';

import 'package:datadog_flags/datadog_flags.dart';
import 'package:datadog_flags/src/flags_store.dart' show flagsDataScope;
import 'package:datadog_flags/src/evaluation_aggregator.dart';
import 'package:datadog_flags/src/intake_platform.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:openfeature_dart_client_sdk/openfeature_dart_client_sdk.dart';
import 'package:openfeature_dart_client_sdk/openfeature_dart_client_sdk_experimental.dart'
    show createIsolatedOpenFeatureAPI;
import 'package:test/test.dart';

const _hashedA =
    'sha256_559aead08264d5795d3909718cdd05abd49572e84fe55590eef31a88a08fdffd';
const _hashedB =
    'sha256_df7e70e5021544f4834bbee64a9e3789febc4be81470df629cad6ddb03320a5c';

void main() {
  late OpenFeatureAPI api;

  setUp(() {
    api = createIsolatedOpenFeatureAPI();
  });

  setUpAll(() {
    registerFallbackValue(Uri.parse('https://example.com'));
    registerFallbackValue(
      http.Request('GET', Uri.parse('https://example.com')),
    );
  });

  tearDown(() => api.shutdown());

  for (final injected in [false, true]) {
    test(
      'provider shares ${injected ? 'injected' : 'owned'} HTTP transport until shutdown',
      () async {
        final transport = _MockHttpClient();
        final requests = <http.Request>[];
        final upload = Completer<http.Response>();
        final uploadStarted = Completer<void>();
        final delegate = MockClient((request) async {
          requests.add(request);
          if (request.url.path == '/api/v2/flagevaluation') {
            uploadStarted.complete();
            return upload.future;
          }
          return _responseFor(request, _assignmentsResponse());
        });
        when(() => transport.send(any())).thenAnswer(
          (invocation) => delegate.send(
            invocation.positionalArguments.single as http.BaseRequest,
          ),
        );
        when(
          () => transport.post(
            any(),
            headers: any(named: 'headers'),
            body: any(named: 'body'),
          ),
        ).thenAnswer(
          (invocation) => delegate.post(
            invocation.positionalArguments.single as Uri,
            headers:
                invocation.namedArguments[#headers] as Map<String, String>?,
            body: invocation.namedArguments[#body],
          ),
        );
        var created = 0;
        await http.runWithClient(
          () async {
            final provider = DatadogProvider.fromConfiguration(
              DatadogFlagsConfiguration(
                datadogConfig: const DatadogFlagsConfig(
                  clientToken: 'client-token',
                  env: 'test',
                  site: DatadogFlagsSite.us1,
                ),
                httpClient: injected ? transport : null,
                evaluationFlushInterval: const Duration(hours: 1),
              ),
            );
            await api.setEvaluationContextAndWait(
              EvaluationContext(targetingKey: 'A'),
            );
            await api.setProviderAndWait(provider);
            expect(
              api.getClient().getBooleanValue('show-paywall', false),
              isTrue,
            );
            await provider.refresh();
            await api.setEvaluationContextAndWait(
              EvaluationContext(targetingKey: 'B'),
            );
            expect(
              api.getClient().getBooleanValue('show-paywall', false),
              isTrue,
            );
            await api.setEvaluationContextAndWait(
              EvaluationContext(targetingKey: 'A'),
            );
            expect(
              api.getClient().getBooleanValue('show-paywall', false),
              isTrue,
            );
            expect(created, injected ? 0 : 1);
            verifyNever(() => transport.close());
            // Retiring context repositories does not flush the shared telemetry.
            expect(
              requests.where((r) => r.url.path != '/precompute-assignments'),
              isEmpty,
            );
            final shuttingDown = provider.shutdown();
            await uploadStarted.future;
            verifyNever(() => transport.close());
            upload.complete(http.Response('{}', 202));
            await shuttingDown;
            await provider.shutdown();
            if (injected) {
              verifyNever(() => transport.close());
            } else {
              verify(() => transport.close()).called(1);
            }
            final evaluations = requests
                .where((r) => r.url.path == '/api/v2/flagevaluation')
                .expand(_evaluationEvents);
            expect(
              {
                for (final event in evaluations)
                  event['targeting_key']: event['evaluation_count'],
              },
              {_hashedA: 2, _hashedB: 1},
            );
          },
          () {
            created++;
            return transport;
          },
        );
        delegate.close();
      },
    );
  }

  for (final awaitShutdown in [true, false]) {
    test(
      're-initialization after '
      '${awaitShutdown ? 'completed' : 'pending'} shutdown uses fresh owned resources',
      () async {
        final created = <_MockHttpClient>[];
        final heldUpload = Completer<http.Response>();
        var evaluationUploads = 0;
        final delegate = MockClient((request) async {
          if (request.url.path == '/api/v2/flagevaluation' &&
              ++evaluationUploads == 1 &&
              !awaitShutdown) {
            return heldUpload.future;
          }
          return _responseFor(request, _assignmentsResponse());
        });
        addTearDown(delegate.close);
        await http.runWithClient(
          () async {
            final provider = DatadogProvider.fromConfiguration(
              const DatadogFlagsConfiguration(
                datadogConfig: DatadogFlagsConfig(
                  clientToken: 'client-token',
                  env: 'test',
                  site: DatadogFlagsSite.us1,
                ),
              ),
            );
            await api.setEvaluationContextAndWait(
              EvaluationContext(targetingKey: 'A'),
            );
            await api.setProviderAndWait(provider);
            api.getClient().getBooleanValue('show-paywall', false);
            final shuttingDown = provider.shutdown();
            if (awaitShutdown) await shuttingDown;
            await provider.initialize(EvaluationContext(targetingKey: 'B'));
            expect(created, hasLength(2));
            if (!heldUpload.isCompleted) {
              heldUpload.complete(http.Response('{}', 202));
            }
            await shuttingDown;
            verify(() => created[0].close()).called(1);
            verifyNever(() => created[1].close());
            expect(
              api.getClient().getBooleanValue('show-paywall', false),
              isTrue,
            );
            await provider.shutdown();
            verifyNever(() => created[0].close());
            verify(() => created[1].close()).called(1);
            verify(
              () => created[1].post(
                any(
                  that: predicate<Uri>(
                    (url) => url.path == '/api/v2/flagevaluation',
                  ),
                ),
                headers: any(named: 'headers'),
                body: any(named: 'body'),
              ),
            ).called(1);
          },
          () {
            final transport = _MockHttpClient();
            when(() => transport.send(any())).thenAnswer(
              (invocation) => delegate.send(
                invocation.positionalArguments.single as http.BaseRequest,
              ),
            );
            when(
              () => transport.post(
                any(),
                headers: any(named: 'headers'),
                body: any(named: 'body'),
              ),
            ).thenAnswer(
              (invocation) => delegate.post(
                invocation.positionalArguments.single as Uri,
                headers:
                    invocation.namedArguments[#headers] as Map<String, String>?,
                body: invocation.namedArguments[#body],
              ),
            );
            created.add(transport);
            return transport;
          },
        );
      },
    );
  }

  for (final afterUpload in [true, false]) {
    test('a concurrent shutdown waits for the telemetry drain, '
        'second call after upload: $afterUpload', () async {
      final upload = Completer<http.Response>();
      final uploadStarted = Completer<void>();
      final created = <_MockHttpClient>[];
      final delegate = MockClient((request) async {
        if (request.url.path == '/api/v2/flagevaluation') {
          uploadStarted.complete();
          return upload.future;
        }
        return _responseFor(request, _assignmentsResponse());
      });
      addTearDown(delegate.close);
      await http.runWithClient(
        () async {
          final provider = DatadogProvider.fromConfiguration(
            const DatadogFlagsConfiguration(
              datadogConfig: DatadogFlagsConfig(
                clientToken: 'client-token',
                env: 'test',
                site: DatadogFlagsSite.us1,
              ),
            ),
          );
          await api.setEvaluationContextAndWait(
            EvaluationContext(targetingKey: 'A'),
          );
          await api.setProviderAndWait(provider);
          api.getClient().getBooleanValue('show-paywall', false);
          final first = provider.shutdown();
          if (afterUpload) await uploadStarted.future;
          var secondDone = false;
          final second = provider.shutdown().then((_) => secondDone = true);
          await uploadStarted.future;
          await pumpEventQueue();
          expect(secondDone, isFalse);
          verifyNever(() => created.single.close());
          upload.complete(http.Response('{}', 202));
          await Future.wait([first, second]);
          verify(() => created.single.close()).called(1);
        },
        () {
          final transport = _MockHttpClient();
          when(() => transport.send(any())).thenAnswer(
            (invocation) => delegate.send(
              invocation.positionalArguments.single as http.BaseRequest,
            ),
          );
          when(
            () => transport.post(
              any(),
              headers: any(named: 'headers'),
              body: any(named: 'body'),
            ),
          ).thenAnswer(
            (invocation) => delegate.post(
              invocation.positionalArguments.single as Uri,
              headers:
                  invocation.namedArguments[#headers] as Map<String, String>?,
              body: invocation.namedArguments[#body],
            ),
          );
          created.add(transport);
          return transport;
        },
      );
    });
  }

  test(
    'a failed shutdown does not fail shutdown after re-initialization',
    () async {
      final created = <_MockHttpClient>[];
      final delegate = MockClient(
        (request) async => _responseFor(request, _assignmentsResponse()),
      );
      addTearDown(delegate.close);
      await http.runWithClient(
        () async {
          final provider = DatadogProvider.fromConfiguration(
            const DatadogFlagsConfiguration(
              datadogConfig: DatadogFlagsConfig(
                clientToken: 'client-token',
                env: 'test',
                site: DatadogFlagsSite.us1,
              ),
            ),
          );
          await provider.initialize(EvaluationContext(targetingKey: 'A'));
          await expectLater(provider.shutdown(), throwsStateError);

          await provider.initialize(EvaluationContext(targetingKey: 'B'));
          expect(created, hasLength(2));
          await provider.shutdown();
          verify(() => created[1].close()).called(1);
        },
        () {
          final transport = _MockHttpClient();
          when(() => transport.send(any())).thenAnswer(
            (invocation) => delegate.send(
              invocation.positionalArguments.single as http.BaseRequest,
            ),
          );
          when(
            () => transport.post(
              any(),
              headers: any(named: 'headers'),
              body: any(named: 'body'),
            ),
          ).thenAnswer(
            (invocation) => delegate.post(
              invocation.positionalArguments.single as Uri,
              headers:
                  invocation.namedArguments[#headers] as Map<String, String>?,
              body: invocation.namedArguments[#body],
            ),
          );
          if (created.isEmpty) {
            when(transport.close).thenThrow(StateError('close failed'));
          }
          created.add(transport);
          return transport;
        },
      );
    },
  );

  test('retiring a context aborts its pending assignment fetch', () async {
    final transport = _MockHttpClient();
    final abortTriggers = <String, Future<void>?>{};
    when(() => transport.send(any())).thenAnswer((invocation) async {
      final request = invocation.positionalArguments.single as http.BaseRequest;
      final body = await request.finalize().bytesToString();
      final key =
          _subject(jsonDecode(body) as Map<String, Object?>)['targeting_key']
              as String;
      if (key == 'B') {
        final trigger = request is http.Abortable ? request.abortTrigger : null;
        abortTriggers[key] = trigger;
        final response = Completer<http.StreamedResponse>();
        unawaited(
          trigger?.then(
            (_) => response.completeError(
              http.RequestAbortedException(request.url),
            ),
          ),
        );
        return response.future;
      }
      return http.StreamedResponse(
        Stream.value(utf8.encode(jsonEncode(_assignmentsResponse()))),
        200,
        request: request,
      );
    });
    final provider = DatadogProvider.fromConfiguration(
      _configuration(transport),
    );
    await api.setEvaluationContextAndWait(EvaluationContext(targetingKey: 'A'));
    await api.setProviderAndWait(provider);
    unawaited(
      api.setEvaluationContextAndWait(EvaluationContext(targetingKey: 'B')),
    );
    await _waitUntil(() => abortTriggers.containsKey('B'));
    await api.setEvaluationContextAndWait(EvaluationContext(targetingKey: 'C'));
    expect(abortTriggers['B'], isNotNull);
    await expectLater(
      abortTriggers['B']!.timeout(const Duration(seconds: 1)),
      completes,
    );
    expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
  });

  test(
    'DateTime attributes preserve available precision and normalize to UTC',
    () async {
      final date = DateTime.parse('2026-01-02T05:30:00.000123+05:30').toLocal();
      final subjects = <Map<String, Object?>>[];
      final provider = DatadogProvider.fromConfiguration(
        _configuration(
          MockClient((request) async {
            subjects.add(
              _subject(jsonDecode(request.body) as Map<String, Object?>),
            );
            return _responseFor(request, _assignmentsResponse());
          }),
        ),
      );
      await api.setEvaluationContextAndWait(
        EvaluationContext(attributes: {'date': date}),
      );
      await api.setProviderAndWait(provider);
      final expected = date.microsecond == 0
          ? '2026-01-02T00:00:00.000Z'
          : '2026-01-02T00:00:00.000123Z';
      expect(
        (subjects.single['targeting_attributes'] as Map)['date'],
        expected,
      );
    },
  );

  test(
    'strict initial retry ignores a late cache until a fresh success',
    () async {
      final store = _MemoryStore();
      await store.write(
        'default',
        FlagsData.fromJson({
          'scope': flagsDataScope(
            const DatadogFlagsConfig(
              clientToken: 'client-token',
              env: 'test',
              site: DatadogFlagsSite.us1,
            ),
          ),
          'flags': {'show-paywall': _assignment(variationValue: true)},
          'context': const FlagsEvaluationContext(targetingKey: 'A').toJson(),
          'date': DateTime.utc(2026).toIso8601String(),
        }),
      );
      final response = Completer<http.Response>();
      final started = Completer<void>();
      var attempts = 0;
      final provider = DatadogProvider.fromConfiguration(
        _configuration(
          MockClient((_) {
            if (++attempts == 1) {
              return Future.value(http.Response('offline', 503));
            }
            started.complete();
            return response.future;
          }),
          store: store,
          initializationTimeout: const Duration(milliseconds: 30),
        ),
      );
      await api.setEvaluationContextAndWait(
        EvaluationContext(
          targetingKey: 'A',
          attributes: {'dd_strict_evaluation_context_switching': true},
        ),
      );
      await expectLater(
        api.setProviderAndWait(provider),
        throwsA(isA<OpenFeatureException>()),
      );
      store.readDelay = const Duration(milliseconds: 60);
      await provider.refresh();
      await started.future;
      expect(api.getClient().getBooleanValue('show-paywall', false), isFalse);
      response.complete(http.Response(jsonEncode(_assignmentsResponse()), 200));
      await _waitUntil(
        () => api.getClient().providerStatus == ProviderStatus.ready,
      );
      expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
    },
  );

  test(
    'fatal context changes terminate while refresh avoids duplicate errors',
    () async {
      final provider = DatadogProvider.fromConfiguration(
        const DatadogFlagsConfiguration(),
      );
      addTearDown(provider.shutdown);
      final events = <ProviderEvent>[];
      provider.events.listen(events.add);
      api = createIsolatedOpenFeatureAPI(
        lifecycleTimeout: const Duration(milliseconds: 100),
      );
      final fatalError = isA<OpenFeatureException>().having(
        (error) => error.errorCode,
        'errorCode',
        ErrorCode.providerFatal,
      );
      await expectLater(api.setProviderAndWait(provider), throwsA(fatalError));
      expect(events, hasLength(1));
      for (final key in ['B', 'C']) {
        await expectLater(
          api.setEvaluationContextAndWait(EvaluationContext(targetingKey: key)),
          throwsA(fatalError),
        );
        expect(api.getClient().providerStatus, ProviderStatus.fatal);
      }
      expect(events, hasLength(3));
      await provider.refresh();
      await provider.refresh();
      expect(events, hasLength(3));
      final details = [
        provider.resolveBooleanValue('flag', false, EvaluationContext.empty),
        provider.resolveStringValue(
          'flag',
          'fallback',
          EvaluationContext.empty,
        ),
        provider.resolveIntegerValue('flag', 17, EvaluationContext.empty),
        provider.resolveDoubleValue('flag', 1.5, EvaluationContext.empty),
        provider.resolveStructureValue('flag', {
          'fallback': true,
        }, EvaluationContext.empty),
      ];
      expect(details.map((d) => d.value), [
        false,
        'fallback',
        17,
        1.5,
        {'fallback': true},
      ]);
      expect(
        details.every((d) => d.errorCode == ErrorCode.providerFatal),
        isTrue,
      );
      expect(
        events.every(
          (e) =>
              e.type == ProviderEventType.error &&
              e.errorCode == ErrorCode.providerFatal,
        ),
        isTrue,
      );
    },
  );

  test(
    'load errors report the failure type without response content',
    () async {
      final provider = DatadogProvider.fromConfiguration(
        _configuration(
          MockClient(
            (_) async => http.Response('private-response-content', 200),
          ),
        ),
      );
      final events = <ProviderEvent>[];
      provider.events.listen(events.add);
      await expectLater(
        api.setProviderAndWait(provider),
        throwsA(isA<OpenFeatureException>()),
      );
      expect(events.last.message, endsWith('invalidResponse.'));
      expect(events.last.message, isNot(contains('private-response-content')));
    },
  );

  test('stores assignments under the OpenFeature domain name', () async {
    final store = _MemoryStore();
    final provider = DatadogProvider.fromConfiguration(
      _configuration(
        MockClient((r) async => _responseFor(r, _assignmentsResponse())),
        store: store,
      ),
    );
    await api.setProviderForDomainAndWait('checkout', provider);
    expect(await store.read('checkout'), isNotNull);
    expect(await store.read('default'), isNull);
  });

  for (final strict in [false, true]) {
    test('late cached failure reports an error, strict=$strict', () async {
      final response = Completer<http.Response>();
      final store = _MemoryStore();
      await store.write(
        'default',
        FlagsData.fromJson({
          'scope': flagsDataScope(
            const DatadogFlagsConfig(
              clientToken: 'client-token',
              env: 'test',
              site: DatadogFlagsSite.us1,
            ),
          ),
          'flags': {'show-paywall': _assignment(variationValue: true)},
          'context': const FlagsEvaluationContext(targetingKey: 'A').toJson(),
          'date': DateTime.utc(2026).toIso8601String(),
        }),
      );
      final provider = DatadogProvider.fromConfiguration(
        _configuration(
          MockClient((_) => response.future),
          store: store,
          initializationTimeout: const Duration(milliseconds: 30),
        ),
      );
      final events = <ProviderEvent>[];
      provider.events.listen(events.add);
      await api.setEvaluationContextAndWait(
        EvaluationContext(
          targetingKey: 'A',
          attributes: {'dd_strict_evaluation_context_switching': strict},
        ),
      );
      await api.setProviderAndWait(provider);
      expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
      events.clear();
      response.complete(http.Response('offline', 503));
      await _waitUntil(
        () => events.any((e) => e.type == ProviderEventType.error),
      );
      expect(events.map((e) => e.type), [
        ProviderEventType.error,
        if (!strict) ProviderEventType.stale,
      ]);
      expect(api.getClient().getBooleanValue('show-paywall', false), !strict);
    });

    test(
      'late previous-key response cannot recreate deleted cache, strict=$strict',
      () async {
        final response = Completer<http.Response>();
        final store = _MemoryStore();
        await store.write(
          'default',
          FlagsData.fromJson({
            'scope': flagsDataScope(
              const DatadogFlagsConfig(
                clientToken: 'client-token',
                env: 'test',
                site: DatadogFlagsSite.us1,
              ),
            ),
            'flags': {'show-paywall': _assignment(variationValue: true)},
            'context': const FlagsEvaluationContext(targetingKey: 'A').toJson(),
            'date': DateTime.utc(2026).toIso8601String(),
          }),
        );
        var attempts = 0;
        final provider = DatadogProvider.fromConfiguration(
          _configuration(
            MockClient(
              (_) => ++attempts == 1
                  ? response.future
                  : Future.value(http.Response('offline', 503)),
            ),
            store: store,
            initializationTimeout: const Duration(milliseconds: 30),
          ),
        );
        await api.setEvaluationContextAndWait(
          EvaluationContext(
            targetingKey: 'A',
            attributes: {'dd_strict_evaluation_context_switching': strict},
          ),
        );
        await api.setProviderAndWait(provider);
        await expectLater(
          api.setEvaluationContextAndWait(
            EvaluationContext(
              targetingKey: 'B',
              attributes: {'dd_strict_evaluation_context_switching': strict},
            ),
          ),
          throwsA(isA<OpenFeatureException>()),
        );
        await store.delete('default');
        expect(await store.read('default'), isNull);
        response.complete(
          http.Response(jsonEncode(_assignmentsResponse()), 200),
        );
        await pumpEventQueue();
        expect(await store.read('default'), isNull);
        expect(api.getClient().getBooleanValue('show-paywall', false), isFalse);
      },
    );
  }

  for (final initiallyStrict in [false, true]) {
    test(
      'strict same-context timeout withholds assignments, initiallyStrict=$initiallyStrict',
      () async {
        var attempts = 0;
        final response = Completer<http.Response>();
        final provider = DatadogProvider.fromConfiguration(
          _configuration(
            MockClient(
              (_) => ++attempts == 1
                  ? Future.value(
                      http.Response(jsonEncode(_assignmentsResponse()), 200),
                    )
                  : response.future,
            ),
            initializationTimeout: const Duration(milliseconds: 30),
          ),
        );
        await api.setEvaluationContextAndWait(
          EvaluationContext(
            targetingKey: 'A',
            attributes: {
              'dd_strict_evaluation_context_switching': initiallyStrict,
            },
          ),
        );
        await api.setProviderAndWait(provider);
        expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
        await expectLater(
          api.setEvaluationContextAndWait(
            EvaluationContext(
              targetingKey: 'A',
              attributes: {'dd_strict_evaluation_context_switching': true},
            ),
          ),
          throwsA(isA<OpenFeatureException>()),
        );
        expect(api.getClient().getBooleanValue('show-paywall', false), isFalse);
        response.complete(
          http.Response(jsonEncode(_assignmentsResponse()), 200),
        );
        await pumpEventQueue();
        expect(api.getClient().getBooleanValue('show-paywall', false), isFalse);
      },
    );
  }

  for (final endpoint in ['/api/v2/exposures', '/api/v2/flagevaluation']) {
    test(
      'shutdown drains retained telemetry after a failed key change: $endpoint',
      () async {
        final requests = <http.Request>[];
        var attempts = 0;
        final provider = DatadogProvider.fromConfiguration(
          _configuration(
            MockClient((r) async {
              requests.add(r);
              if (r.url.path == '/precompute-assignments' && ++attempts > 1) {
                return http.Response('offline', 503);
              }
              return _responseFor(r, _assignmentsResponse());
            }),
            trackTelemetry: true,
          ),
        );
        await api.setEvaluationContextAndWait(
          EvaluationContext(targetingKey: 'A'),
        );
        await api.setProviderAndWait(provider);
        api.getClient().getBooleanValue('show-paywall', false);
        await expectLater(
          api.setEvaluationContextAndWait(EvaluationContext(targetingKey: 'B')),
          throwsA(isA<OpenFeatureException>()),
        );
        expect(requests.where((r) => r.url.path == endpoint), isEmpty);
        await api.shutdown();
        expect(requests.where((r) => r.url.path == endpoint), hasLength(1));
      },
    );
  }

  test(
    'failed identity change keeps outgoing telemetry retries alive',
    () async {
      EvaluationAggregator.maxBatchSize = 1;
      addTearDown(
        () => EvaluationAggregator.maxBatchSize =
            EvaluationAggregator.defaultMaxBatchSize,
      );
      final initialUpload = Completer<http.Response>();
      final started = Completer<void>();
      var assignments = 0;
      var attempts = 0;
      final delivered = <Map<String, Object?>>[];
      final provider = DatadogProvider.fromConfiguration(
        _configuration(
          MockClient((request) async {
            if (request.url.path == '/api/v2/flagevaluation') {
              if (++attempts == 1) {
                started.complete();
                return initialUpload.future;
              }
              delivered.addAll(_evaluationEvents(request));
              return http.Response('{}', 202);
            }
            if (request.url.path == '/precompute-assignments' &&
                ++assignments > 1) {
              return http.Response('offline', 503);
            }
            return _responseFor(request, _assignmentsResponse());
          }),
          trackTelemetry: true,
        ),
      );
      await api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: 'A'),
      );
      await api.setProviderAndWait(provider);
      expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
      await started.future;
      await expectLater(
        api.setEvaluationContextAndWait(EvaluationContext(targetingKey: 'B')),
        throwsA(isA<OpenFeatureException>()),
      );
      expect(api.getClient().getBooleanValue('show-paywall', false), isFalse);
      initialUpload.complete(http.Response('offline', 503));
      await _waitUntil(() => delivered.isNotEmpty);
      expect(delivered.single['targeting_key'], _hashedA);
      await api.shutdown();
      expect(attempts, 2);
    },
  );

  test(
    'late cached response preserves outgoing telemetry after identity failure',
    () async {
      EvaluationAggregator.maxBatchSize = 1;
      addTearDown(
        () => EvaluationAggregator.maxBatchSize =
            EvaluationAggregator.defaultMaxBatchSize,
      );
      final initialUpload = Completer<http.Response>();
      final started = Completer<void>();
      final firstAssignment = Completer<http.Response>();
      final store = _MemoryStore();
      await store.write(
        'default',
        FlagsData.fromJson({
          'scope': flagsDataScope(
            const DatadogFlagsConfig(
              clientToken: 'client-token',
              env: 'test',
              site: DatadogFlagsSite.us1,
            ),
          ),
          'flags': {'show-paywall': _assignment(variationValue: true)},
          'context': const FlagsEvaluationContext(targetingKey: 'A').toJson(),
          'date': DateTime.utc(2026).toIso8601String(),
        }),
      );
      var assignments = 0;
      var attempts = 0;
      final delivered = <Map<String, Object?>>[];
      final provider = DatadogProvider.fromConfiguration(
        _configuration(
          MockClient((request) async {
            if (request.url.path == '/api/v2/flagevaluation') {
              if (++attempts == 1) {
                started.complete();
                return initialUpload.future;
              }
              delivered.addAll(_evaluationEvents(request));
              return http.Response('{}', 202);
            }
            if (request.url.path == '/precompute-assignments') {
              if (++assignments == 1) {
                return firstAssignment.future;
              }
              return http.Response('offline', 503);
            }
            return _responseFor(request, _assignmentsResponse());
          }),
          trackTelemetry: true,
          store: store,
          initializationTimeout: const Duration(milliseconds: 20),
        ),
      );
      await api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: 'A'),
      );
      await api.setProviderAndWait(provider);
      expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
      await started.future;
      await expectLater(
        api.setEvaluationContextAndWait(EvaluationContext(targetingKey: 'B')),
        throwsA(isA<OpenFeatureException>()),
      );
      expect(api.getClient().getBooleanValue('show-paywall', false), isFalse);
      firstAssignment.complete(
        http.Response(jsonEncode(_assignmentsResponse()), 200),
      );
      await Future<void>.delayed(Duration.zero);
      initialUpload.complete(http.Response('offline', 503));
      await _waitUntil(() => delivered.isNotEmpty);
      expect(delivered.single['targeting_key'], _hashedA);
      await api.shutdown();
      expect(attempts, 2);
    },
  );

  for (final key in <String?>[null, '', 'user']) {
    test('attribute-only change retains assignments for key $key', () async {
      var requests = 0;
      final pending = Completer<http.Response>();
      final provider = DatadogProvider.fromConfiguration(
        _configuration(
          MockClient((request) {
            if (request.url.path != '/precompute-assignments') {
              return Future.value(http.Response('{}', 202));
            }
            if (++requests == 1) {
              return Future.value(
                http.Response(jsonEncode(_assignmentsResponse()), 200),
              );
            }
            return pending.future;
          }),
        ),
      );
      await api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: key, attributes: {'plan': 'free'}),
      );
      await api.setProviderAndWait(provider);
      final operation = expectLater(
        api.setEvaluationContextAndWait(
          EvaluationContext(targetingKey: key, attributes: {'plan': 'pro'}),
        ),
        throwsA(isA<OpenFeatureException>()),
      );
      await _waitUntil(() => requests == 2);
      expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
      pending.complete(http.Response('offline', 503));
      await operation;
      expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
    });
  }

  for (final attributes in <Map<String, Object?>>[
    {
      'date': DateTime.utc(2026, 1, 2),
      'nested': {
        'dates': [DateTime.utc(2026, 1, 2)],
      },
    },
    {
      'nan': double.nan,
      'infinity': double.infinity,
      'nested': [double.negativeInfinity],
    },
  ]) {
    test('normalizes context attributes ${attributes.keys}', () async {
      final subjects = <Map<String, Object?>>[];
      final provider = DatadogProvider.fromConfiguration(
        _configuration(
          MockClient((request) async {
            if (request.url.path == '/precompute-assignments') {
              subjects.add(
                _subject(jsonDecode(request.body) as Map<String, Object?>),
              );
            }
            return _responseFor(request, _assignmentsResponse());
          }),
        ),
      );
      await api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: 'A', attributes: attributes),
      );
      await api.setProviderAndWait(provider);
      await api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: 'B', attributes: attributes),
      );
      expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
      expect(subjects, hasLength(2));
      for (final subject in subjects) {
        final sent = subject['targeting_attributes'] as Map<String, Object?>;
        if (attributes.containsKey('date')) {
          expect(sent['date'], '2026-01-02T00:00:00.000Z');
          expect(jsonDecode(sent['nested'] as String), {
            'dates': ['2026-01-02T00:00:00.000Z'],
          });
        } else {
          expect(sent['nan'], isNull);
          expect(sent['infinity'], isNull);
          expect(jsonDecode(sent['nested'] as String), [null]);
        }
      }
    });
  }

  test(
    'refresh after deadline retries initialization and recovers late',
    () async {
      var requests = 0;
      final response = Completer<http.Response>();
      final provider = DatadogProvider.fromConfiguration(
        _configuration(
          MockClient((_) {
            requests++;
            return response.future;
          }),
          initializationTimeout: const Duration(milliseconds: 20),
        ),
      );
      await expectLater(
        api.setProviderAndWait(provider),
        throwsA(isA<OpenFeatureException>()),
      );
      await provider.refresh();
      expect(requests, 2);
      response.complete(http.Response(jsonEncode(_assignmentsResponse()), 200));
      await _waitUntil(
        () => api.getClient().providerStatus == ProviderStatus.ready,
      );
      expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
    },
  );

  for (final withStore in [false, true]) {
    test(
      'failed refresh retains usable assignments and reports stale (store: $withStore)',
      () async {
        var requests = 0;
        final events = <ProviderEvent>[];
        final provider = DatadogProvider.fromConfiguration(
          _configuration(
            MockClient(
              (_) async => ++requests == 1
                  ? http.Response(jsonEncode(_assignmentsResponse()), 200)
                  : http.Response('offline', 503),
            ),
            store: withStore ? _MemoryStore() : null,
          ),
        );
        provider.events.listen(events.add);
        await api.setProviderAndWait(provider);
        events.clear();
        await provider.refresh();
        expect(events.map((e) => e.type), [
          ProviderEventType.error,
          ProviderEventType.stale,
        ]);
        expect(events.first.message, contains('503'));
        expect(api.getClient().providerStatus, ProviderStatus.stale);
        expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
      },
    );
  }

  test(
    'refresh after failed initialization uses a matching stored snapshot',
    () async {
      final store = _MemoryStore();
      final provider = DatadogProvider.fromConfiguration(
        _configuration(
          MockClient((_) async => http.Response('offline', 503)),
          store: store,
        ),
      );
      await api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: 'A'),
      );
      await expectLater(
        api.setProviderAndWait(provider),
        throwsA(isA<OpenFeatureException>()),
      );
      await store.write(
        'default',
        FlagsData.fromJson({
          'scope': flagsDataScope(
            const DatadogFlagsConfig(
              clientToken: 'client-token',
              env: 'test',
              site: DatadogFlagsSite.us1,
            ),
          ),
          'flags': {'show-paywall': _assignment(variationValue: true)},
          'context': const FlagsEvaluationContext(targetingKey: 'A').toJson(),
          'date': DateTime.utc(2026).toIso8601String(),
        }),
      );
      await provider.refresh();
      expect(api.getClient().providerStatus, ProviderStatus.stale);
      expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
    },
  );

  test(
    'reconciliation deadline with a matching snapshot recovers to ready',
    () async {
      final store = _MemoryStore();
      final secondResponse = Completer<http.Response>();
      var assignmentRequests = 0;
      final events = <ProviderEventType>[];
      final provider = DatadogProvider.fromConfiguration(
        _configuration(
          MockClient((request) {
            if (request.url.path != '/precompute-assignments') {
              return Future.value(http.Response('{}', 202));
            }
            if (++assignmentRequests == 1) {
              return Future.value(
                http.Response(jsonEncode(_assignmentsResponse()), 200),
              );
            }
            return secondResponse.future;
          }),
          store: store,
          initializationTimeout: const Duration(milliseconds: 100),
        ),
      );
      provider.events.listen((event) => events.add(event.type));
      await api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: 'first'),
      );
      await api.setProviderAndWait(provider);
      await store.write(
        DatadogFlags.defaultClientName,
        FlagsData.fromJson({
          'scope': flagsDataScope(
            const DatadogFlagsConfig(
              clientToken: 'client-token',
              env: 'test',
              site: DatadogFlagsSite.us1,
            ),
          ),
          'flags': {'show-paywall': _assignment(variationValue: false)},
          'context': const FlagsEvaluationContext(
            targetingKey: 'second',
          ).toJson(),
          'date': DateTime.utc(2026).toIso8601String(),
        }),
      );
      await api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: 'second'),
      );
      final client = api.getClient();
      expect(client.providerStatus, ProviderStatus.stale);
      var details = client.getBooleanDetails('show-paywall', true);
      expect(details.value, isFalse);
      expect(details.reason, 'CACHED');
      expect(events, [
        ProviderEventType.ready,
        ProviderEventType.reconciling,
        ProviderEventType.contextChanged,
        ProviderEventType.stale,
      ]);

      secondResponse.complete(
        http.Response(jsonEncode(_assignmentsResponse()), 200),
      );
      await _waitUntil(() => client.providerStatus == ProviderStatus.ready);
      details = client.getBooleanDetails('show-paywall', false);
      expect(details.value, isTrue);
      expect(details.reason, 'TARGETING_MATCH');
    },
  );

  test(
    'refresh during reconciliation does not quarantine the provider',
    () async {
      api = createIsolatedOpenFeatureAPI(
        lifecycleTimeout: const Duration(seconds: 2),
      );
      final pendingB = Completer<http.Response>();
      final subjects = <String?>[];
      final provider = DatadogProvider.fromConfiguration(
        _configuration(
          MockClient((request) {
            if (request.url.path != '/precompute-assignments') {
              return Future.value(http.Response('{}', 202));
            }
            final subject =
                _subject(
                      jsonDecode(request.body) as Map<String, Object?>,
                    )['targeting_key']
                    as String?;
            subjects.add(subject);
            if (subjects.length == 2) return pendingB.future;
            return Future.value(
              http.Response(
                jsonEncode(_assignmentsResponse(booleanValue: subject == 'A')),
                200,
              ),
            );
          }),
          initializationTimeout: const Duration(seconds: 1),
        ),
      );
      await api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: 'A'),
      );
      await api.setProviderAndWait(provider);
      final reconciliation = api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: 'B'),
      );
      await _waitUntil(() => subjects.length == 2);
      final refreshing = provider.refresh();
      pendingB.complete(
        http.Response(
          jsonEncode(_assignmentsResponse(booleanValue: false)),
          200,
        ),
      );
      await Future.wait([reconciliation, refreshing]);
      expect(api.getClient().providerStatus, ProviderStatus.ready);
      expect(api.getClient().getBooleanValue('show-paywall', true), isFalse);
      expect(subjects, ['A', 'B', 'B']);
    },
  );

  for (final firstKey in <String?>[null, '']) {
    test('missing and empty keys share telemetry, first: $firstKey', () async {
      final requests = <http.Request>[];
      final provider = DatadogProvider.fromConfiguration(
        _configuration(
          MockClient((request) async {
            requests.add(request);
            return _responseFor(request, _assignmentsResponse());
          }),
          trackTelemetry: true,
        ),
      );
      await api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: firstKey),
      );
      await api.setProviderAndWait(provider);
      expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
      await api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: firstKey == null ? '' : null),
      );
      expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
      await api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: 'another-user'),
      );
      expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
      await api.shutdown();

      final exposures = requests
          .where((request) => request.url.path.contains('exposure'))
          .expand((request) => request.body.trim().split('\n'))
          .map((line) => jsonDecode(line) as Map<String, dynamic>)
          .toList();
      expect(exposures, hasLength(2));
      expect(exposures.map((event) => event['subject']['id']), [
        '',
        'another-user',
      ]);
      final evaluations = requests
          .where((request) => request.url.path == '/api/v2/flagevaluation')
          .expand(_evaluationEvents)
          .toList();
      expect(evaluations, hasLength(2));
      expect(evaluations.map((event) => event['evaluation_count']), [2, 1]);
    });
  }

  for (final stream in ['evaluations', 'exposures']) {
    test('$stream upload during frequent context changes', () async {
      final requests = <http.Request>[];
      var exposureAttempts = 0;
      final provider = DatadogProvider.fromConfiguration(
        _configuration(
          MockClient((request) async {
            requests.add(request);
            if (stream == 'exposures' &&
                request.url.path == '/api/v2/exposures' &&
                ++exposureAttempts == 1) {
              return http.Response('retry', 503);
            }
            return _responseFor(request, _assignmentsResponse());
          }),
          trackTelemetry: true,
          evaluationFlushInterval: const Duration(seconds: 1),
        ),
      );
      await api.setProviderAndWait(provider);
      expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
      final duration = stream == 'exposures'
          ? const Duration(seconds: 12)
          : const Duration(seconds: 3);
      final interval = stream == 'exposures'
          ? const Duration(milliseconds: 200)
          : const Duration(milliseconds: 20);
      final elapsed = Stopwatch()..start();
      var revision = 0;
      while (elapsed.elapsed < duration) {
        await Future<void>.delayed(interval);
        await api.setEvaluationContextAndWait(
          EvaluationContext(attributes: {'revision': ++revision}),
        );
        expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
      }
      elapsed.stop();
      final path = stream == 'exposures'
          ? '/api/v2/exposures'
          : '/api/v2/flagevaluation';
      // Inspect requests before shutdown can drain the queued telemetry.
      final uploads = requests.where((request) => request.url.path == path);
      expect(uploads.length, greaterThanOrEqualTo(2));
      if (stream == 'exposures') {
        final event =
            jsonDecode(uploads.first.body.trim()) as Map<String, dynamic>;
        expect(event['flag'], {'key': 'show-paywall'});
        expect(event['subject']['id'], '');
      } else {
        expect(_evaluationEvents(uploads.first), isNotEmpty);
      }
    });
  }

  test(
    'evaluation retries keep their deadline across context changes',
    () async {
      var attempts = 0;
      final delivered = <Map<String, Object?>>[];
      EvaluationAggregator.maxBatchSize = 1;
      addTearDown(
        () => EvaluationAggregator.maxBatchSize =
            EvaluationAggregator.defaultMaxBatchSize,
      );
      final provider = DatadogProvider.fromConfiguration(
        _configuration(
          MockClient((request) async {
            if (request.url.path == '/api/v2/flagevaluation') {
              if (++attempts == 1) {
                EvaluationAggregator.maxBatchSize =
                    EvaluationAggregator.defaultMaxBatchSize;
                return http.Response('retry', 503);
              }
              delivered.addAll(_evaluationEvents(request));
            }
            return _responseFor(request, _assignmentsResponse());
          }),
          trackTelemetry: true,
          evaluationFlushInterval: const Duration(seconds: 30),
        ),
      );
      await api.setProviderAndWait(provider);
      expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
      final elapsed = Stopwatch()..start();
      var revision = 0;
      while (elapsed.elapsed < const Duration(seconds: 1)) {
        await Future<void>.delayed(const Duration(milliseconds: 20));
        await api.setEvaluationContextAndWait(
          EvaluationContext(attributes: {'revision': ++revision}),
        );
      }
      elapsed.stop();
      expect(attempts, 2);
      expect(delivered.single['flag'], {'key': 'show-paywall'});
      expect(delivered.single['evaluation_count'], 1);
    },
  );

  test('unchanged refresh preserves exposure deduplication', () async {
    final requests = <http.Request>[];
    final provider = DatadogProvider.fromConfiguration(
      _configuration(
        MockClient((request) async {
          requests.add(request);
          return _responseFor(request, _assignmentsResponse());
        }),
        trackTelemetry: true,
      ),
    );
    await api.setEvaluationContextAndWait(
      EvaluationContext(targetingKey: 'same-user'),
    );
    await api.setProviderAndWait(provider);
    expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
    await provider.refresh();
    expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
    await api.shutdown();
    final exposures = requests.where((r) => r.url.path.contains('exposure'));
    expect(exposures, hasLength(1));
  });

  test('failed sign-out requires an API retry before refresh', () async {
    var failAnonymous = true;
    final subjects = <String?>[];
    final provider = DatadogProvider.fromConfiguration(
      _configuration(
        MockClient((request) async {
          if (request.url.path != '/precompute-assignments') {
            return http.Response('{}', 202);
          }
          final subject =
              _subject(
                    jsonDecode(request.body) as Map<String, Object?>,
                  )['targeting_key']
                  as String?;
          subjects.add(subject);
          if (subject == '' && failAnonymous) {
            return http.Response('offline', 503);
          }
          return http.Response(
            jsonEncode(_assignmentsResponse(booleanValue: subject == 'A')),
            200,
          );
        }),
      ),
    );
    await api.setEvaluationContextAndWait(EvaluationContext(targetingKey: 'A'));
    await api.setProviderAndWait(provider);
    await expectLater(
      api.setEvaluationContextAndWait(EvaluationContext.empty),
      throwsA(isA<OpenFeatureException>()),
    );
    failAnonymous = false;
    await expectLater(provider.refresh(), throwsStateError);
    expect(subjects, ['A', '']);
    expect(api.getClient().getBooleanValue('show-paywall', false), isFalse);
    await api.setEvaluationContextAndWait(EvaluationContext.empty);
    expect(api.getClient().providerStatus, ProviderStatus.ready);
    expect(api.getClient().getBooleanValue('show-paywall', true), isFalse);
    expect(subjects, ['A', '', '']);
  });

  test('changed serial ID still emits an exposure after refresh', () async {
    final requests = <http.Request>[];
    var serialId = 1;
    final provider = DatadogProvider.fromConfiguration(
      _configuration(
        MockClient((request) async {
          requests.add(request);
          return _responseFor(request, {
            'data': {
              'attributes': {
                'flags': {
                  'show-paywall': _assignment(
                    variationValue: true,
                    serialId: serialId,
                  ),
                },
              },
            },
          });
        }),
        trackTelemetry: true,
      ),
    );
    await api.setEvaluationContextAndWait(
      EvaluationContext(targetingKey: 'same-user'),
    );
    await api.setProviderAndWait(provider);
    expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
    serialId = 2;
    await provider.refresh();
    expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
    await api.shutdown();
    expect(
      requests
          .where((r) => r.url.path.contains('exposure'))
          .expand((r) => r.body.split('\n')),
      hasLength(2),
    );
  });

  test('shutdown fences a refresh waiting for reconciliation', () async {
    final pendingB = Completer<http.Response>();
    var calls = 0;
    final provider = DatadogProvider.fromConfiguration(
      _configuration(
        MockClient((request) async {
          if (++calls == 2) return pendingB.future;
          return _responseFor(request, _assignmentsResponse());
        }),
      ),
    );
    await provider.initialize(EvaluationContext(targetingKey: 'A'));
    final reconciling = provider.onContextChanged(
      EvaluationContext(targetingKey: 'A'),
      EvaluationContext(targetingKey: 'B'),
    );
    await _waitUntil(() => calls == 2);
    final refreshing = provider.refresh();
    final refreshExpectation = expectLater(refreshing, throwsStateError);
    await provider.shutdown();
    pendingB.complete(http.Response(jsonEncode(_assignmentsResponse()), 200));
    await Future.wait([reconciling, refreshExpectation]);
    expect(calls, 2);
    expect(
      provider
          .resolveBooleanValue('show-paywall', false, EvaluationContext.empty)
          .errorCode,
      ErrorCode.providerNotReady,
    );
  });

  for (final refreshCount in [1, 2]) {
    test(
      'in-flight exposure retries after $refreshCount runtime replacements',
      () async {
        await runZoned(
          () async {
            final firstUpload = Completer<http.Response>();
            final started = Completer<void>();
            var attempts = 0;
            var successes = 0;
            final provider = DatadogProvider.fromConfiguration(
              _configuration(
                MockClient((request) async {
                  if (request.url.path.contains('exposure')) {
                    attempts++;
                    if (attempts == 1) {
                      started.complete();
                      return firstUpload.future;
                    }
                    successes++;
                    return http.Response('{}', 202);
                  }
                  return _responseFor(request, _assignmentsResponse());
                }),
                trackTelemetry: true,
              ),
            );
            await api.setEvaluationContextAndWait(
              EvaluationContext(targetingKey: 'subject'),
            );
            await api.setProviderAndWait(provider);
            expect(
              api.getClient().getBooleanValue('show-paywall', false),
              isTrue,
            );
            await started.future.timeout(const Duration(seconds: 2));
            for (var i = 0; i < refreshCount; i++) {
              await provider.refresh();
            }
            firstUpload.complete(http.Response('offline', 503));
            expect(
              api.getClient().getBooleanValue('show-paywall', false),
              isTrue,
            );
            await api.shutdown();
            expect(attempts, 2);
            expect(successes, 1);
          },
          zoneSpecification: ZoneSpecification(
            createTimer: (self, parent, zone, duration, callback) =>
                parent.createTimer(
                  zone,
                  duration == const Duration(seconds: 10)
                      ? Duration.zero
                      : duration,
                  callback,
                ),
          ),
        );
      },
    );
  }

  for (final reconcile in [false, true]) {
    test(
      'late initial response retains active runtime during ${reconcile ? 'reconciliation' : 'refresh'}',
      () async {
        final store = _MemoryStore();
        await store.write(
          'default',
          FlagsData.fromJson({
            'scope': flagsDataScope(
              const DatadogFlagsConfig(
                clientToken: 'client-token',
                env: 'test',
                site: DatadogFlagsSite.us1,
              ),
            ),
            'flags': {'show-paywall': _assignment(variationValue: true)},
            'context': const FlagsEvaluationContext(targetingKey: 'A').toJson(),
            'date': DateTime.utc(2026).toIso8601String(),
          }),
        );
        final initialResponse = Completer<http.Response>();
        final replacementResponse = Completer<http.Response>();
        var requests = 0;
        final provider = DatadogProvider.fromConfiguration(
          _configuration(
            MockClient(
              (_) => ++requests == 1
                  ? initialResponse.future
                  : replacementResponse.future,
            ),
            store: store,
            initializationTimeout: const Duration(milliseconds: 100),
          ),
        );
        await api.setEvaluationContextAndWait(
          EvaluationContext(targetingKey: 'A'),
        );
        await api.setProviderAndWait(provider);
        expect(
          api.getClient().getBooleanDetails('show-paywall', false).reason,
          'CACHED',
        );
        final replacing = reconcile
            ? expectLater(
                api.setEvaluationContextAndWait(
                  EvaluationContext(
                    targetingKey: 'A',
                    attributes: {'plan': 'pro'},
                  ),
                ),
                throwsA(isA<OpenFeatureException>()),
              )
            : provider.refresh();
        await _waitUntil(() => requests == 2);
        initialResponse.complete(
          http.Response(jsonEncode(_assignmentsResponse()), 200),
        );
        await Future<void>.delayed(Duration.zero);
        var details = api.getClient().getBooleanDetails('show-paywall', false);
        expect(details.value, isTrue);
        expect(details.errorCode, isNull);
        replacementResponse.complete(http.Response('offline', 503));
        await replacing;
        details = api.getClient().getBooleanDetails('show-paywall', false);
        expect(details.value, isTrue);
        expect(details.errorCode, isNull);
      },
    );
  }

  for (final (operation, replacements) in [
    ('refresh', 1),
    ('refresh', 2),
    ('reconcile', 1),
    ('signout', 1),
  ]) {
    test(
      'in-flight evaluation retries after $replacements $operation replacements',
      () async {
        EvaluationAggregator.maxBatchSize = 1;
        addTearDown(
          () => EvaluationAggregator.maxBatchSize =
              EvaluationAggregator.defaultMaxBatchSize,
        );
        final initialUpload = Completer<http.Response>();
        final started = Completer<void>();
        final delivered = <Map<String, Object?>>[];
        var attempts = 0;
        final provider = DatadogProvider.fromConfiguration(
          _configuration(
            MockClient((request) async {
              if (request.url.path == '/api/v2/flagevaluation') {
                if (++attempts == 1) {
                  started.complete();
                  return initialUpload.future;
                }
                delivered.addAll(_evaluationEvents(request));
                return http.Response('{}', 202);
              }
              return _responseFor(request, _assignmentsResponse());
            }),
            trackTelemetry: true,
          ),
        );
        await api.setEvaluationContextAndWait(
          EvaluationContext(targetingKey: 'A'),
        );
        await api.setProviderAndWait(provider);
        expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
        await started.future;
        for (var i = 0; i < replacements; i++) {
          if (operation == 'signout') {
            await api.setEvaluationContextAndWait(EvaluationContext.empty);
          } else if (operation == 'reconcile') {
            await api.setEvaluationContextAndWait(
              EvaluationContext(targetingKey: 'B'),
            );
          } else {
            await provider.refresh();
          }
        }
        initialUpload.complete(http.Response('offline', 503));
        await Future<void>.delayed(Duration.zero);
        expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
        await api.shutdown();
        final counts = <String, int>{};
        for (final event in delivered) {
          final subject = event['targeting_key'] as String? ?? '';
          counts.update(
            subject,
            (count) => count + (event['evaluation_count']! as int),
            ifAbsent: () => event['evaluation_count']! as int,
          );
        }
        expect(
          counts,
          operation == 'signout'
              ? {_hashedA: 1, '': 1}
              : operation == 'reconcile'
              ? {_hashedA: 1, _hashedB: 1}
              : {_hashedA: 2},
        );
        expect(attempts, 2);
      },
    );
  }

  test('queued evaluation retries after runtime replacement', () async {
    final delivered = <Map<String, Object?>>[];
    var attempts = 0;
    final provider = DatadogProvider.fromConfiguration(
      _configuration(
        MockClient((request) async {
          if (request.url.path == '/api/v2/flagevaluation') {
            if (++attempts == 1) return http.Response('offline', 503);
            delivered.addAll(_evaluationEvents(request));
            return http.Response('{}', 202);
          }
          return _responseFor(request, _assignmentsResponse());
        }),
        trackTelemetry: true,
        evaluationFlushInterval: const Duration(seconds: 1),
      ),
    );
    await api.setEvaluationContextAndWait(EvaluationContext(targetingKey: 'A'));
    await api.setProviderAndWait(provider);
    expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
    await provider.refresh();
    expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
    await _waitUntil(() => delivered.isNotEmpty);
    await api.shutdown();
    expect(delivered.single['evaluation_count'], 2);
    expect(delivered.single['targeting_key'], _hashedA);
    expect(attempts, 2);
  });

  test('evaluates obfuscated assignments and restores them from cache', () async {
    final store = _MemoryStore();
    var offline = false;
    final configuration = _configuration(
      MockClient((request) async {
        if (offline) return http.Response('offline', 503);
        return _responseFor(request, {
          'data': {
            'attributes': {
              'obfuscated': true,
              'obfuscation': {
                'scheme': 'flag-key-sha256-v1',
                'salt': '000102030405060708090a0b0c0d0e0f',
              },
              'flags': {
                // The upstream obfuscation fixture encodes the original key 'flag'.
                '9817872c144b018abd77e3915bd77e2c27f4f534dccff8ffaca27361e3a5e1ee':
                    _assignment(variationValue: true, serialId: 42),
              },
            },
          },
        });
      }),
      store: store,
    );
    await api.setEvaluationContextAndWait(
      EvaluationContext(targetingKey: 'subject'),
    );
    await api.setProviderAndWait(
      DatadogProvider.fromConfiguration(configuration),
    );
    final details = api.getClient().getBooleanDetails('flag', false);
    expect(details.value, isTrue);
    expect(details.reason, 'TARGETING_MATCH');
    expect(details.flagMetadata, {
      '__dd_eval_timestamp_ms': isA<int>(),
      '__dd_observe_full_evaluation_data': false,
      DatadogProvider.allocationKeyMetadata: 'allocation-a',
      '__dd_split_serial_id': 42,
      'doLog': true,
      'variationType': 'boolean',
      '__dd_allocation_key': 'allocation-a',
      '__dd_do_log': true,
      '__dd_evaluation_reason': 'TARGETING_MATCH',
      '__dd_exposure_cache_hit': false,
    });
    expect(api.getClient().providerStatus, ProviderStatus.ready);

    offline = true;
    await api.setProviderAndWait(
      DatadogProvider.fromConfiguration(configuration),
    );
    final cached = api.getClient().getBooleanDetails('flag', false);
    expect(cached.value, isTrue);
    expect(cached.reason, 'CACHED');
    expect(
      {...cached.flagMetadata}..remove('__dd_eval_timestamp_ms'),
      {...details.flagMetadata}..remove('__dd_eval_timestamp_ms'),
    );
    expect(cached.flagMetadata['__dd_eval_timestamp_ms'], isA<int>());
    expect(api.getClient().providerStatus, ProviderStatus.stale);
  });

  test('shutdown releases timers and ignores a pending refresh', () async {
    final timers = <Timer>[];
    const flushInterval = Duration(seconds: 37);
    await runZoned(
      () async {
        final response = Completer<http.Response>();
        var assignmentRequests = 0;
        final provider = DatadogProvider.fromConfiguration(
          _configuration(
            MockClient((request) {
              if (request.url.path != '/precompute-assignments') {
                return Future.value(http.Response('{}', 202));
              }
              if (++assignmentRequests == 1) {
                return Future.value(
                  http.Response(jsonEncode(_assignmentsResponse()), 200),
                );
              }
              return response.future;
            }),
            trackTelemetry: true,
            evaluationFlushInterval: flushInterval,
          ),
        );
        await provider.initialize(EvaluationContext(targetingKey: 'subject'));
        expect(timers.any((timer) => timer.isActive), isTrue);
        final refreshing = provider.refresh();
        await _waitUntil(() => assignmentRequests == 2);
        await provider.shutdown();
        await provider.shutdown();
        expect(timers.every((timer) => !timer.isActive), isTrue);
        final details = provider.resolveBooleanValue(
          'show-paywall',
          false,
          EvaluationContext.empty,
        );
        expect(
          details.errorMessage,
          'The Datadog provider has not loaded assignments.',
        );
        response.complete(
          http.Response(jsonEncode(_assignmentsResponse()), 200),
        );
        await refreshing;
        expect(timers.every((timer) => !timer.isActive), isTrue);
      },
      zoneSpecification: ZoneSpecification(
        createTimer: (self, parent, zone, duration, callback) {
          final timer = parent.createTimer(zone, duration, callback);
          if (duration == flushInterval) timers.add(timer);
          return timer;
        },
        createPeriodicTimer: (self, parent, zone, duration, callback) {
          final timer = parent.createPeriodicTimer(zone, duration, callback);
          timers.add(timer);
          return timer;
        },
      ),
    );
  });

  test(
    'cached reconciliation stays stale after OpenFeature commits the context',
    () async {
      final store = _MemoryStore();
      var fail = false;
      final provider = DatadogProvider.fromConfiguration(
        _configuration(
          MockClient(
            (_) async => fail
                ? http.Response('offline', 503)
                : http.Response(jsonEncode(_assignmentsResponse()), 200),
          ),
          store: store,
        ),
      );
      await api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: 'first'),
      );
      await api.setProviderAndWait(provider);
      await store.write(
        'default',
        FlagsData.fromJson({
          'scope': flagsDataScope(
            const DatadogFlagsConfig(
              clientToken: 'client-token',
              env: 'test',
              site: DatadogFlagsSite.us1,
            ),
          ),
          'flags': {'show-paywall': _assignment(variationValue: false)},
          'context': const FlagsEvaluationContext(
            targetingKey: 'second',
          ).toJson(),
          'date': DateTime.utc(2026).toIso8601String(),
        }),
      );
      fail = true;
      await api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: 'second'),
      );
      expect(api.getClient().providerStatus, ProviderStatus.stale);
      expect(api.getClient().getBooleanValue('show-paywall', true), isFalse);
    },
  );

  test('maps typed details, errors, and Datadog metadata', () async {
    final requests = <http.Request>[];
    final provider = DatadogProvider.fromConfiguration(
      _configuration(
        MockClient((request) async {
          requests.add(request);
          return _responseFor(request, _assignmentsResponse());
        }),
      ),
    );

    await api.setEvaluationContextAndWait(
      EvaluationContext(
        targetingKey: 'user-123',
        attributes: const {'plan': 'pro'},
      ),
    );
    await api.setProviderAndWait(provider);
    final client = api.getClient();

    final boolean = client.getBooleanDetails('show-paywall', false);
    expect(boolean.value, isTrue);
    expect(boolean.variant, 'enabled');
    expect(boolean.reason, 'TARGETING_MATCH');
    expect(boolean.flagMetadata, {
      '__dd_eval_timestamp_ms': isA<int>(),
      '__dd_observe_full_evaluation_data': false,
      DatadogProvider.allocationKeyMetadata: 'allocation-a',
      '__dd_split_serial_id': 42,
      'doLog': true,
      'variationType': 'boolean',
      '__dd_allocation_key': 'allocation-a',
      '__dd_do_log': true,
      '__dd_evaluation_reason': 'TARGETING_MATCH',
      '__dd_exposure_cache_hit': false,
    });
    expect(client.getStringValue('theme', 'light'), 'dark');
    expect(client.getIntegerValue('max-items', 1), 3);
    expect(client.getDoubleValue('ratio', 1), 0.5);

    final structure = client.getStructureDetails('config', const {});
    expect(structure.value, {
      'enabled': true,
      'labels': ['a', 'b'],
    });
    expect(() => structure.value['changed'] = true, throwsUnsupportedError);
    expect(
      () => (structure.value['labels']! as List<Object?>).add('c'),
      throwsUnsupportedError,
    );

    final missing = client.getBooleanDetails('missing', false);
    expect(missing.value, isFalse);
    expect(missing.errorCode, ErrorCode.flagNotFound);
    expect(missing.reason, 'ERROR');

    final mismatch = client.getIntegerDetails('show-paywall', 7);
    expect(mismatch.value, 7);
    expect(mismatch.errorCode, ErrorCode.typeMismatch);
    expect(mismatch.reason, 'ERROR');

    final precompute = requests.singleWhere(
      (request) => request.url.path == '/precompute-assignments',
    );
    final requestBody = jsonDecode(precompute.body) as Map<String, Object?>;
    expect(_subject(requestBody), containsPair('targeting_key', 'user-123'));
  });

  test(
    'targeting-key change returns defaults until reconciliation succeeds',
    () async {
      final requests = <http.Request>[];
      final nextContextResponse = Completer<http.Response>();
      var assignmentRequestCount = 0;
      final providerEvents = <ProviderEventType>[];
      final provider = DatadogProvider.fromConfiguration(
        _configuration(
          MockClient((request) {
            requests.add(request);
            if (request.url.path != '/precompute-assignments') {
              return Future.value(http.Response('{}', 202));
            }
            assignmentRequestCount += 1;
            if (assignmentRequestCount == 1) {
              return Future.value(
                http.Response(jsonEncode(_assignmentsResponse()), 200),
              );
            }
            return nextContextResponse.future;
          }),
        ),
      );
      provider.events.listen((event) => providerEvents.add(event.type));

      await api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: 'user-first'),
      );
      await api.setProviderAndWait(provider);
      final client = api.getClient();
      expect(client.getBooleanValue('show-paywall', false), isTrue);

      final reconcile = api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: 'user-second'),
      );
      await _waitUntil(() => assignmentRequestCount == 2);

      expect(client.providerStatus, ProviderStatus.reconciling);
      expect(
        client.getBooleanDetails('show-paywall', false).errorCode,
        ErrorCode.providerNotReady,
      );

      nextContextResponse.complete(
        http.Response(
          jsonEncode(_assignmentsResponse(booleanValue: false)),
          200,
        ),
      );
      await reconcile;

      expect(client.providerStatus, ProviderStatus.ready);
      expect(client.getBooleanValue('show-paywall', true), isFalse);
      expect(providerEvents, [
        ProviderEventType.ready,
        ProviderEventType.reconciling,
        ProviderEventType.contextChanged,
      ]);

      final subjects = requests
          .where((request) => request.url.path == '/precompute-assignments')
          .map(
            (request) => _subject(
              jsonDecode(request.body) as Map<String, Object?>,
            )['targeting_key'],
          )
          .toList();
      expect(subjects, ['user-first', 'user-second']);
    },
  );

  test('failed targeting-key change returns defaults', () async {
    var assignmentRequestCount = 0;
    final provider = DatadogProvider.fromConfiguration(
      _configuration(
        MockClient((request) async {
          if (request.url.path != '/precompute-assignments') {
            return http.Response('{}', 202);
          }
          assignmentRequestCount += 1;
          if (assignmentRequestCount == 1) {
            return http.Response(jsonEncode(_assignmentsResponse()), 200);
          }
          return http.Response('unavailable', 503);
        }),
      ),
    );

    await api.setEvaluationContextAndWait(
      EvaluationContext(targetingKey: 'user-first'),
    );
    await api.setProviderAndWait(provider);
    final client = api.getClient();

    await expectLater(
      api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: 'user-second'),
      ),
      throwsA(isA<OpenFeatureException>()),
    );

    expect(client.providerStatus, ProviderStatus.error);
    expect(client.getBooleanValue('show-paywall', false), isFalse);
  });

  test('uses matching stored assignments with stale provider status', () async {
    final store = _MemoryStore();
    await store.write(
      DatadogFlags.defaultClientName,
      FlagsData.fromJson({
        'scope': flagsDataScope(
          const DatadogFlagsConfig(
            clientToken: 'client-token',
            env: 'test',
            site: DatadogFlagsSite.us1,
          ),
        ),
        'flags': {
          'show-paywall': _assignment(variationValue: true, serialId: 7),
        },
        'context': const FlagsEvaluationContext(
          targetingKey: 'cached-user',
        ).toJson(),
        'date': DateTime.utc(2026, 8, 26).toIso8601String(),
      }),
    );
    final providerEvents = <ProviderEventType>[];
    final provider = DatadogProvider.fromConfiguration(
      _configuration(
        MockClient((request) async => http.Response('unavailable', 503)),
        store: store,
      ),
    );
    provider.events.listen((event) => providerEvents.add(event.type));

    await api.setEvaluationContextAndWait(
      EvaluationContext(targetingKey: 'cached-user'),
    );
    await api.setProviderAndWait(provider);

    final client = api.getClient();
    expect(client.providerStatus, ProviderStatus.stale);
    expect(client.getBooleanValue('show-paywall', false), isTrue);
    expect(providerEvents, [ProviderEventType.ready, ProviderEventType.stale]);
  });

  test('recovers when initial assignments arrive after the deadline', () async {
    final assignmentResponse = Completer<http.Response>();
    var assignmentRequestCount = 0;
    final providerEvents = <ProviderEventType>[];
    final provider = DatadogProvider.fromConfiguration(
      _configuration(
        MockClient((request) {
          if (request.url.path != '/precompute-assignments') {
            return Future.value(http.Response('{}', 202));
          }
          assignmentRequestCount += 1;
          return assignmentResponse.future;
        }),
        initializationTimeout: const Duration(milliseconds: 100),
      ),
    );
    provider.events.listen((event) => providerEvents.add(event.type));

    await api.setEvaluationContextAndWait(
      EvaluationContext(targetingKey: 'user-123'),
    );
    final registration = api.setProviderAndWait(provider);
    await _waitUntil(() => assignmentRequestCount == 1);
    await expectLater(registration, throwsA(isA<OpenFeatureException>()));

    final client = api.getClient();
    expect(client.providerStatus, ProviderStatus.error);
    expect(client.getBooleanValue('show-paywall', false), isFalse);

    assignmentResponse.complete(
      http.Response(jsonEncode(_assignmentsResponse()), 200),
    );
    await _waitUntil(() => client.providerStatus == ProviderStatus.ready);

    expect(client.getBooleanValue('show-paywall', false), isTrue);
    expect(providerEvents, [ProviderEventType.error, ProviderEventType.ready]);
  });

  test(
    'does not apply late assignments from a failed reconciliation',
    () async {
      final nextContextResponse = Completer<http.Response>();
      var assignmentRequestCount = 0;
      final provider = DatadogProvider.fromConfiguration(
        _configuration(
          MockClient((request) {
            if (request.url.path != '/precompute-assignments') {
              return Future.value(http.Response('{}', 202));
            }
            assignmentRequestCount += 1;
            if (assignmentRequestCount == 1) {
              return Future.value(
                http.Response(jsonEncode(_assignmentsResponse()), 200),
              );
            }
            return nextContextResponse.future;
          }),
          initializationTimeout: const Duration(milliseconds: 100),
        ),
      );

      await api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: 'user-first'),
      );
      await api.setProviderAndWait(provider);
      final client = api.getClient();

      final reconciliation = api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: 'user-second'),
      );
      await _waitUntil(() => assignmentRequestCount == 2);
      await expectLater(reconciliation, throwsA(isA<OpenFeatureException>()));
      expect(client.providerStatus, ProviderStatus.error);
      expect(client.getBooleanValue('show-paywall', false), isFalse);

      nextContextResponse.complete(
        http.Response(
          jsonEncode(_assignmentsResponse(booleanValue: true)),
          200,
        ),
      );
      await Future<void>.delayed(const Duration(milliseconds: 20));

      expect(client.providerStatus, ProviderStatus.error);
      expect(client.getBooleanValue('show-paywall', false), isFalse);
    },
  );

  test(
    'preserves Datadog evaluation telemetry without claiming tracking',
    () async {
      final requests = <http.Request>[];
      final provider = DatadogProvider.fromConfiguration(
        _configuration(
          MockClient((request) async {
            requests.add(request);
            return _responseFor(request, _assignmentsResponse());
          }),
          trackTelemetry: true,
        ),
      );

      expect(provider, isNot(isA<TrackingProvider>()));
      await api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: 'user-123'),
      );
      await api.setProviderAndWait(provider);
      api.getClient().getBooleanValue('show-paywall', false);
      api.getClient().track('checkout');
      await api.shutdown();

      expect(
        requests.where((request) => request.url.path == '/api/v2/exposures'),
        hasLength(1),
      );
      expect(
        requests.where(
          (request) => request.url.path == '/api/v2/flagevaluation',
        ),
        hasLength(1),
      );
    },
  );

  test('reports structure mismatches without logging an exposure', () async {
    final requests = <http.Request>[];
    final provider = DatadogProvider.fromConfiguration(
      _configuration(
        MockClient((request) async {
          requests.add(request);
          return _responseFor(
            request,
            _assignmentsResponse(configValue: const ['not-a-structure']),
          );
        }),
        trackTelemetry: true,
      ),
    );

    await api.setEvaluationContextAndWait(
      EvaluationContext(targetingKey: 'user-123'),
    );
    await api.setProviderAndWait(provider);

    final details = api.getClient().getStructureDetails('config', const {});
    expect(details.value, isEmpty);
    expect(details.errorCode, ErrorCode.typeMismatch);

    await api.shutdown();
    expect(
      requests.where((request) => request.url.path == '/api/v2/exposures'),
      isEmpty,
    );
  });

  test('returns provider-not-ready defaults before initialization', () {
    final provider = DatadogProvider.fromConfiguration(
      _configuration(MockClient((_) async => http.Response('', 500))),
    );

    final details = provider.resolveBooleanValue(
      'flag',
      false,
      EvaluationContext.empty,
    );

    expect(details.value, isFalse);
    expect(details.errorCode, ErrorCode.providerNotReady);
    expect(details.reason, 'ERROR');
  });

  test('recovers from fatal configuration by replacing the provider', () async {
    final provider = DatadogProvider.fromConfiguration(
      const DatadogFlagsConfiguration(),
    );

    await expectLater(
      api.setProviderAndWait(provider),
      throwsA(isA<OpenFeatureException>()),
    );

    final client = api.getClient();
    expect(client.providerStatus, ProviderStatus.fatal);
    final failed = client.getBooleanDetails('show-paywall', false);
    expect(failed.value, isFalse);
    expect(failed.errorCode, ErrorCode.providerFatal);

    final replacement = DatadogProvider.fromConfiguration(
      _configuration(
        MockClient(
          (request) async => _responseFor(request, _assignmentsResponse()),
        ),
      ),
    );
    await api.setProviderAndWait(replacement);

    expect(client.providerStatus, ProviderStatus.ready);
    final recovered = client.getBooleanDetails('show-paywall', false);
    expect(recovered.value, isTrue);
    expect(recovered.errorCode, isNull);
    expect(recovered.reason, 'TARGETING_MATCH');
  });
  test(
    'published assignments survive a store write that never finishes',
    () async {
      final store = _BlockedWriteStore();
      final provider = DatadogProvider.fromConfiguration(
        _configuration(
          MockClient(
            (request) async => _responseFor(request, _assignmentsResponse()),
          ),
          store: store,
          initializationTimeout: const Duration(milliseconds: 100),
        ),
      );
      await api.setProviderAndWait(provider);
      expect(api.getClient().providerStatus, ProviderStatus.ready);
      expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
      expect(store.writes, 1);
      await api.shutdown();
      store.release.complete();
    },
  );

  test(
    'cached timeout reports stale until the pending request succeeds',
    () async {
      final store = _MemoryStore();
      await store.write(
        'default',
        FlagsData.fromJson({
          'scope': flagsDataScope(
            const DatadogFlagsConfig(
              clientToken: 'client-token',
              env: 'test',
              site: DatadogFlagsSite.us1,
            ),
          ),
          'flags': {'show-paywall': _assignment(variationValue: true)},
          'context': const FlagsEvaluationContext(
            targetingKey: 'cached',
          ).toJson(),
          'date': DateTime.utc(2026).toIso8601String(),
        }),
      );
      final response = Completer<http.Response>();
      final events = <ProviderEvent>[];
      final provider = DatadogProvider.fromConfiguration(
        _configuration(
          MockClient((_) => response.future),
          store: store,
          initializationTimeout: const Duration(milliseconds: 100),
        ),
      );
      provider.events.listen(events.add);
      await api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: 'cached'),
      );
      await api.setProviderAndWait(provider);
      expect(api.getClient().providerStatus, ProviderStatus.stale);
      expect(api.getClient().getBooleanValue('show-paywall', false), isTrue);
      expect(
        api.getClient().getBooleanDetails('show-paywall', false).reason,
        'CACHED',
      );
      expect(events.last.message, isNot(contains('failed')));
      response.complete(
        http.Response(
          jsonEncode(_assignmentsResponse(booleanValue: false)),
          200,
        ),
      );
      await _waitUntil(
        () => api.getClient().providerStatus == ProviderStatus.ready,
      );
      expect(api.getClient().getBooleanValue('show-paywall', true), isFalse);
      expect(
        api.getClient().getBooleanDetails('show-paywall', true).reason,
        'TARGETING_MATCH',
      );
    },
  );

  for (final timeout in [
    null,
    Duration.zero,
    const Duration(seconds: -1),
    const Duration(seconds: 21),
  ]) {
    test(
      'rejects unsafe lifecycle budget $timeout before starting HTTP',
      () async {
        var requests = 0;
        final provider = DatadogProvider.fromConfiguration(
          _configuration(
            MockClient((_) async {
              requests++;
              return http.Response('', 500);
            }),
            initializationTimeout: timeout,
          ),
        );
        await expectLater(
          api.setProviderAndWait(provider),
          throwsA(isA<OpenFeatureException>()),
        );
        expect(requests, 0);
        expect(api.getClient().providerStatus, ProviderStatus.fatal);
      },
    );
  }

  test('direct context races cannot publish a superseded response', () async {
    final first = Completer<http.Response>();
    var requests = 0;
    final events = <ProviderEventType>[];
    final provider = DatadogProvider.fromConfiguration(
      _configuration(
        MockClient((request) {
          requests++;
          if (requests == 1) return first.future;
          return Future.value(
            http.Response(
              jsonEncode(_assignmentsResponse(booleanValue: false)),
              200,
            ),
          );
        }),
      ),
    );
    provider.events.listen((event) => events.add(event.type));
    addTearDown(provider.shutdown);
    final old = provider.initialize(EvaluationContext(targetingKey: 'old'));
    await _waitUntil(() => requests == 1);
    await provider.onContextChanged(
      EvaluationContext(targetingKey: 'old'),
      EvaluationContext(targetingKey: 'new'),
    );
    first.complete(http.Response(jsonEncode(_assignmentsResponse()), 200));
    await old;
    expect(events, [
      ProviderEventType.reconciling,
      ProviderEventType.contextChanged,
    ]);
    expect(
      provider
          .resolveBooleanValue('show-paywall', true, EvaluationContext.empty)
          .value,
      isFalse,
    );
  });

  for (final key in <String?>[null, '']) {
    test('sign-out to $key retires assignments when loading fails', () async {
      var requests = 0;
      final provider = DatadogProvider.fromConfiguration(
        _configuration(
          MockClient(
            (_) async => ++requests == 1
                ? http.Response(jsonEncode(_assignmentsResponse()), 200)
                : http.Response('offline', 503),
          ),
        ),
      );
      await api.setEvaluationContextAndWait(
        EvaluationContext(targetingKey: 'private-user'),
      );
      await api.setProviderAndWait(provider);
      await expectLater(
        api.setEvaluationContextAndWait(EvaluationContext(targetingKey: key)),
        throwsA(isA<OpenFeatureException>()),
      );
      expect(api.getClient().getBooleanValue('show-paywall', false), isFalse);
    });
  }

  for (var offset = 0; offset < 7; offset++) {
    test(
      'shutdown fences direct initialization at microtask $offset',
      () async {
        final response = Completer<http.Response>();
        final events = <ProviderEvent>[];
        final store = _MemoryStore();
        final provider = DatadogProvider.fromConfiguration(
          _configuration(MockClient((_) => response.future), store: store),
        );
        provider.events.listen(events.add);
        final initializing = provider.initialize(
          EvaluationContext(targetingKey: 'retired'),
        );
        for (var i = 0; i < offset; i++) {
          await Future<void>.value();
        }
        await provider.shutdown();
        await provider.shutdown();
        final count = events.length;
        response.complete(
          http.Response(jsonEncode(_assignmentsResponse()), 200),
        );
        await initializing;
        expect(events, hasLength(count));
        expect(await store.read('default'), isNull);
        expect(
          provider
              .resolveBooleanValue(
                'show-paywall',
                false,
                EvaluationContext.empty,
              )
              .errorCode,
          ErrorCode.providerNotReady,
        );
      },
    );
  }

  group('a dropped flag selection', () {
    final printed = <String>[];

    setUp(() {
      printed.clear();
      DatadogProvider.verbosity = FlagsLoggerLevel.error;
      addTearDown(() => DatadogProvider.verbosity = null);
    });

    DatadogProvider newProvider() => DatadogProvider.fromConfiguration(
      _configuration(
        MockClient(
          (request) async => _responseFor(request, _assignmentsResponse()),
        ),
        flagSelection: FlagSelection(tags: ['t' * 201]),
      ),
    );

    Future<void> capturePrints(Future<void> Function() body) => runZoned(
      body,
      zoneSpecification: ZoneSpecification(
        print: (_, _, _, line) => printed.add(line),
      ),
    );

    int dropLogs() =>
        printed.where((line) => line.contains('was not sent')).length;

    test('is logged once across context changes and refreshes', () async {
      final provider = newProvider();
      await capturePrints(() async {
        await api.setEvaluationContextAndWait(
          EvaluationContext(targetingKey: 'A'),
        );
        await api.setProviderAndWait(provider);
        await api.setEvaluationContextAndWait(
          EvaluationContext(targetingKey: 'B'),
        );
        await provider.refresh();
      });
      expect(dropLogs(), 1);
    });

    test('is logged once for each provider', () async {
      await capturePrints(() async {
        await api.setEvaluationContextAndWait(
          EvaluationContext(targetingKey: 'A'),
        );
        await api.setProviderAndWait(newProvider());
        await api.setProviderAndWait(newProvider());
      });
      expect(dropLogs(), 2);
    });
  });
}

DatadogFlagsConfiguration _configuration(
  http.Client client, {
  DatadogFlagsStore? store,
  bool trackTelemetry = false,
  Duration evaluationFlushInterval =
      DatadogFlagsConfiguration.defaultEvaluationFlushInterval,
  Duration? initializationTimeout =
      DatadogFlagsConfiguration.defaultInitializationTimeout,
  FlagSelection? flagSelection,
}) {
  return DatadogFlagsConfiguration(
    datadogConfig: const DatadogFlagsConfig(
      clientToken: 'client-token',
      env: 'test',
      site: DatadogFlagsSite.us1,
      applicationId: 'application-id',
      service: 'test-service',
      version: '1.0.0',
    ),
    httpClient: client,
    store: store,
    initializationTimeout: initializationTimeout,
    trackExposures: trackTelemetry,
    trackEvaluations: trackTelemetry,
    evaluationFlushInterval: evaluationFlushInterval,
    flagSelection: flagSelection,
  );
}

http.Response _responseFor(
  http.Request request,
  Map<String, Object?> assignments,
) {
  if (request.url.path == '/precompute-assignments') {
    return http.Response(jsonEncode(assignments), 200);
  }
  return http.Response('{}', 202);
}

Map<String, Object?> _assignmentsResponse({
  bool booleanValue = true,
  Object configValue = const {
    'enabled': true,
    'labels': ['a', 'b'],
  },
}) {
  return {
    'data': {
      'attributes': {
        'flags': {
          'show-paywall': _assignment(
            variationValue: booleanValue,
            serialId: 42,
          ),
          'theme': _assignment(
            allocationKey: 'allocation-b',
            variationKey: 'dark',
            variationType: 'string',
            variationValue: 'dark',
          ),
          'max-items': _assignment(
            allocationKey: 'allocation-c',
            variationKey: 'three',
            variationType: 'integer',
            variationValue: 3,
          ),
          'ratio': _assignment(
            allocationKey: 'allocation-d',
            variationKey: 'half',
            variationType: 'float',
            variationValue: 0.5,
          ),
          'config': _assignment(
            allocationKey: 'allocation-e',
            variationKey: 'object',
            variationType: 'object',
            variationValue: configValue,
          ),
        },
      },
    },
  };
}

Map<String, Object?> _assignment({
  String allocationKey = 'allocation-a',
  String variationKey = 'enabled',
  String variationType = 'boolean',
  required Object variationValue,
  int? serialId,
}) {
  return {
    'allocationKey': allocationKey,
    'variationKey': variationKey,
    'variationType': variationType,
    'variationValue': variationValue,
    'reason': 'TARGETING_MATCH',
    'doLog': true,
    'serialId': ?serialId,
  };
}

Map<String, Object?> _subject(Map<String, Object?> request) {
  final data = request['data']! as Map<String, Object?>;
  final attributes = data['attributes']! as Map<String, Object?>;
  return attributes['subject']! as Map<String, Object?>;
}

Future<void> _waitUntil(bool Function() condition) async {
  for (var attempt = 0; attempt < 2000; attempt += 1) {
    if (condition()) {
      return;
    }
    await Future<void>.delayed(const Duration(milliseconds: 1));
  }
  fail('Condition was not met before timeout.');
}

final class _MemoryStore implements DatadogFlagsStore {
  final Map<String, FlagsData> _values = {};
  Duration readDelay = Duration.zero;

  @override
  Future<void> delete(String clientName) async {
    _values.remove(clientName);
  }

  @override
  Future<FlagsData?> read(String clientName) async {
    if (readDelay > Duration.zero) await Future<void>.delayed(readDelay);
    return _values[clientName];
  }

  @override
  Future<void> write(String clientName, FlagsData data) async {
    _values[clientName] = data;
  }
}

final class _BlockedWriteStore implements DatadogFlagsStore {
  final release = Completer<void>();
  int writes = 0;
  @override
  Future<FlagsData?> read(String clientName) async => null;
  @override
  Future<void> write(String clientName, FlagsData data) {
    writes++;
    return release.future;
  }

  @override
  Future<void> delete(String clientName) async {}
}

List<Map<String, Object?>> _evaluationEvents(http.Request request) {
  if (isWebFlagsIntake) {
    return request.body
        .split('\n')
        .where((line) => line.isNotEmpty)
        .map((line) => jsonDecode(line) as Map<String, Object?>)
        .toList();
  }
  final body = jsonDecode(request.body) as Map<String, Object?>;
  return (body['flagEvaluations'] as List<Object?>)
      .cast<Map<String, Object?>>();
}

class _MockHttpClient extends Mock implements http.Client {}
