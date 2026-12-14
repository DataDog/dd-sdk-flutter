// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'dart:async';
import 'dart:convert';

import 'package:datadog_flags/datadog_flags.dart';
import 'package:datadog_flags/src/assignment.dart';
import 'package:datadog_flags/src/evaluation_aggregator.dart';
import 'package:datadog_flags/src/evaluation_details.dart';
import 'package:datadog_flags/src/flags_runtime.dart';
import 'package:datadog_flags/src/intake_platform.dart';
import 'package:datadog_flags/src/sdk_metadata.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:test/test.dart';

void main() {
  test('applies normalized evaluation privacy policy', () async {
    final requests = <http.Request>[];
    final aggregator = _aggregator(requests: requests);
    addTearDown(aggregator.shutdown);
    const context = FlagsEvaluationContext(
      targetingKey: 'user-1',
      attributes: {'plan': 'pro'},
    );

    for (final level in TelemetryDetailLevel.values) {
      aggregator.recordDetails(
        details: DatadogFlagEvaluationDetails<Object?>(
          flagKey: level.name,
          value: true,
          valueType: DatadogFlagValueType.boolean,
          variant: 'on',
          reason: 'TARGETING_MATCH',
          evaluatedAtMs: 123,
          telemetryPolicy: TelemetryPolicy(evaluations: level),
          allocationKey: 'allocation-a',
          doLog: true,
          isPresentInAssignment: true,
        ),
        evaluationContext: context,
      );
    }
    await aggregator.flush();

    final events = _flagEvaluations(_evaluationRequests(requests).single);
    expect(events.map((event) => (event['flag']! as Map)['key']), [
      'anonymous',
      'pseudonymous',
      'full',
    ]);
    final anonymous = events[0];
    expect(anonymous['targeting_key'], '');
    expect(
      anonymous['context'] as Map? ?? const {},
      isNot(contains('evaluation')),
    );
    final pseudonymous = events[1];
    expect(
      pseudonymous['targeting_key'],
      'sha256_c6c289e49e9c05b2145860387b73bcb18df43fb09a1e4a4a9713c76c88bb541b',
    );
    expect(
      pseudonymous['context'] as Map? ?? const {},
      isNot(contains('evaluation')),
    );
    final full = events[2];
    expect(full['targeting_key'], 'user-1');
    expect(full['context'], containsPair('evaluation', {'plan': 'pro'}));
  });

  test('distinguishes configured DEFAULT from a runtime default', () async {
    final requests = <http.Request>[];
    final aggregator = _aggregator(requests: requests);
    addTearDown(aggregator.shutdown);
    const context = FlagsEvaluationContext(targetingKey: 'user-1');

    for (final (flagKey, allocationKey, variant) in [
      ('configured', 'allocation-a', 'control'),
      ('runtime', null, null),
      ('empty-allocation', '', 'control'),
      ('empty-variant', 'allocation-b', ''),
    ]) {
      aggregator.recordDetails(
        details: DatadogFlagEvaluationDetails<Object?>(
          flagKey: flagKey,
          value: false,
          valueType: DatadogFlagValueType.boolean,
          variant: variant,
          reason: 'DEFAULT',
          evaluatedAtMs: 123,
          telemetryPolicy: const TelemetryPolicy(
            evaluations: TelemetryDetailLevel.full,
          ),
          allocationKey: allocationKey,
          doLog: false,
          isPresentInAssignment: variant != null,
        ),
        evaluationContext: context,
      );
    }
    await aggregator.flush();

    final events = _flagEvaluations(_evaluationRequests(requests).single);
    final configured = events.singleWhere(
      (event) => (event['flag']! as Map)['key'] == 'configured',
    );
    expect(configured['runtime_default_used'], isNull);
    expect(configured['allocation'], {'key': 'allocation-a'});
    expect(configured['variant'], {'key': 'control'});
    for (final flagKey in ['runtime', 'empty-allocation', 'empty-variant']) {
      final runtime = events.singleWhere(
        (event) => (event['flag']! as Map)['key'] == flagKey,
      );
      expect(runtime['runtime_default_used'], isTrue);
      expect(runtime['allocation'], isNull);
      expect(runtime['variant'], isNull);
    }
  });

  for (final runtimeFirst in [false, true]) {
    test('does not aggregate runtime defaults with successful evaluations '
        '(runtime first: $runtimeFirst)', () async {
      final requests = <http.Request>[];
      final aggregator = _aggregator(requests: requests);
      addTearDown(aggregator.shutdown);
      const context = FlagsEvaluationContext(targetingKey: 'user-1');
      final successful = DatadogFlagEvaluationDetails<Object?>(
        flagKey: 'flag',
        value: false,
        valueType: DatadogFlagValueType.boolean,
        reason: 'STATIC',
        evaluatedAtMs: 123,
        telemetryPolicy: const TelemetryPolicy(),
        doLog: false,
        isPresentInAssignment: false,
      );
      final runtimeDefault = DatadogFlagEvaluationDetails<Object?>(
        flagKey: 'flag',
        value: false,
        valueType: DatadogFlagValueType.boolean,
        reason: 'DEFAULT',
        evaluatedAtMs: 124,
        telemetryPolicy: const TelemetryPolicy(),
        doLog: false,
        isPresentInAssignment: false,
      );

      for (final details
          in runtimeFirst
              ? [runtimeDefault, successful]
              : [successful, runtimeDefault]) {
        aggregator.recordDetails(details: details, evaluationContext: context);
      }
      await aggregator.flush();

      final events = _flagEvaluations(_evaluationRequests(requests).single);
      expect(events, hasLength(2));
      expect(events.map((event) => event['runtime_default_used']).toSet(), {
        null,
        true,
      });
      expect(events.map((event) => event['evaluation_count']), everyElement(1));
    });
  }

  test(
    'aggregates evaluation bounds by timestamp rather than arrival',
    () async {
      final requests = <http.Request>[];
      final aggregator = _aggregator(requests: requests);
      addTearDown(aggregator.shutdown);

      for (final timestamp in [200, 100]) {
        aggregator.recordDetails(
          details: DatadogFlagEvaluationDetails<Object?>(
            flagKey: 'flag',
            value: true,
            variant: 'on',
            reason: 'TARGETING_MATCH',
            evaluatedAtMs: timestamp,
            telemetryPolicy: const TelemetryPolicy(),
            allocationKey: 'allocation',
            targetingRuleKey: 'rule',
            doLog: true,
            isPresentInAssignment: true,
          ),
          evaluationContext: const FlagsEvaluationContext(targetingKey: 'user'),
        );
      }
      await aggregator.flush();

      final event = _flagEvaluations(
        _evaluationRequests(requests).single,
      ).single;
      expect(event['first_evaluation'], 100);
      expect(event['last_evaluation'], 200);
      expect(event['evaluation_count'], 2);
    },
  );

  test(
    'does not aggregate evaluations from different targeting rules',
    () async {
      final requests = <http.Request>[];
      final aggregator = _aggregator(requests: requests);
      addTearDown(aggregator.shutdown);

      for (final rule in ['rule-a', 'rule-b']) {
        aggregator.recordDetails(
          details: DatadogFlagEvaluationDetails<Object?>(
            flagKey: 'flag',
            value: true,
            variant: 'on',
            reason: 'TARGETING_MATCH',
            evaluatedAtMs: 100,
            telemetryPolicy: const TelemetryPolicy(),
            allocationKey: 'allocation',
            targetingRuleKey: rule,
            doLog: true,
            isPresentInAssignment: true,
          ),
          evaluationContext: const FlagsEvaluationContext(targetingKey: 'user'),
        );
      }
      await aggregator.flush();

      final events = _flagEvaluations(_evaluationRequests(requests).single);
      expect(events, hasLength(2));
      expect(events.map((event) => event['targeting_rule']), [
        {'key': 'rule-a'},
        {'key': 'rule-b'},
      ]);
    },
  );

  test('batch and periodic triggers preserve increasing backoff', () async {
    EvaluationAggregator.maxBatchSize = 1;
    final requests = <http.Request>[];
    final clock = Stopwatch()..start();
    final times = <int>[];
    final client = MockClient((request) async {
      requests.add(request);
      times.add(clock.elapsedMilliseconds);
      return http.Response('{}', times.length < 3 ? 503 : 202);
    });
    final aggregator = _aggregator(
      requests: requests,
      httpClient: client,
      flushInterval: const Duration(milliseconds: 20),
    );
    addTearDown(aggregator.shutdown);
    void record(String key) => aggregator.recordEvaluation(
      flagKey: key,
      assignment: _assignment(),
      evaluationContext: const FlagsEvaluationContext(targetingKey: 'A'),
      error: null,
    );
    record('first');
    await _waitUntil(() => times.length == 1);
    for (var i = 0; i < 10; i++) {
      record('next-$i');
      await aggregator.flush();
    }
    expect(times, hasLength(1));
    await _waitUntil(() => times.length == 2);
    for (var i = 0; i < 10; i++) {
      record('later-$i');
      await aggregator.flush();
    }
    expect(times, hasLength(2));
    await _waitUntil(() => times.length == 3);
    expect(times[1] - times[0], greaterThanOrEqualTo(390));
    expect(times[2] - times[1], greaterThanOrEqualTo(790));
    record('after-success');
    await _waitUntil(() => times.length == 4);
    expect(times[3] - times[2], lessThan(400));
  });

  tearDown(() {
    EvaluationAggregator.maxBatchSize =
        EvaluationAggregator.defaultMaxBatchSize;
    EvaluationAggregator.uploadTimeout =
        EvaluationAggregator.defaultUploadTimeout;
  });

  test('periodic flush repeats and stops retrying after shutdown', () async {
    final requests = <http.Request>[];
    final aggregator = _aggregator(
      requests: requests,
      flushInterval: const Duration(milliseconds: 20),
      httpClient: MockClient((request) async {
        requests.add(request);
        return http.Response('{}', requests.length < 3 ? 202 : 503);
      }),
    );
    addTearDown(aggregator.shutdown);

    for (var i = 1; i <= 3; i++) {
      aggregator.recordEvaluation(
        flagKey: 'flag-$i',
        assignment: _assignment(),
        evaluationContext: const FlagsEvaluationContext(targetingKey: 'A'),
        error: null,
      );
      await _waitUntil(() => requests.length == i);
    }
    await aggregator.shutdown();
    final countAfterDrain = requests.length;
    // Failed batches remain pending, so another timer would attempt an upload.
    await Future<void>.delayed(const Duration(milliseconds: 700));
    expect(requests, hasLength(countAfterDrain));
  });

  test('aggregates matching flag evaluations into one intake event', () async {
    final requests = <http.Request>[];
    final dates = [
      DateTime.fromMillisecondsSinceEpoch(1000),
      DateTime.fromMillisecondsSinceEpoch(2000),
    ];
    final aggregator = _aggregator(
      requests: requests,
      dateProvider: () => dates.removeAt(0),
    );
    addTearDown(aggregator.shutdown);

    aggregator.recordEvaluation(
      flagKey: 'checkout.enabled',
      assignment: _assignment(),
      evaluationContext: const FlagsEvaluationContext(
        targetingKey: 'user-123',
        attributes: {'companyId': '1', 'plan': 'pro'},
      ),
      error: null,
    );
    aggregator.recordEvaluation(
      flagKey: 'checkout.enabled',
      assignment: _assignment(),
      evaluationContext: const FlagsEvaluationContext(
        targetingKey: 'user-123',
        attributes: {'plan': 'pro', 'companyId': '1'},
      ),
      error: null,
    );

    await aggregator.flush();

    final request = _evaluationRequests(requests).single;
    _expectIntakeMetadata(request, nativeContentType: 'application/json');

    final evaluation = _flagEvaluations(request).single;
    expect(evaluation['flag'], {'key': 'checkout.enabled'});
    expect(evaluation['variant'], {'key': 'enabled'});
    expect(evaluation['allocation'], {'key': 'allocation-a'});
    expect(evaluation['targeting_key'], 'user-123');
    expect(evaluation['first_evaluation'], 1000);
    expect(evaluation['last_evaluation'], 2000);
    expect(evaluation['evaluation_count'], 2);
    expect(evaluation['context'], {
      'evaluation': {'companyId': '1', 'plan': 'pro'},
      if (isWebFlagsIntake)
        'dd': {
          'service': 'shopping-cart',
          'rum': {
            'application': {'id': 'application-id'},
          },
        },
    });
    if (!isWebFlagsIntake) {
      final body = jsonDecode(request.body) as Map<String, Object?>;
      expect(body['context'], {
        'env': 'staging',
        'service': 'shopping-cart',
        'version': '1.2.3',
        'rum': {
          'application': {'id': 'application-id'},
        },
      });
    }
    expect(evaluation.containsKey('runtime_default_used'), isFalse);
  });

  for (final keys in <List<String?>>[
    [null, ''],
    ['', null],
  ]) {
    test('normalizes empty-subject telemetry in order $keys', () async {
      final requests = <http.Request>[];
      final aggregator = _aggregator(requests: requests);
      addTearDown(aggregator.shutdown);

      for (final key in [...keys, 'user-123']) {
        aggregator.recordEvaluation(
          flagKey: 'checkout.enabled',
          assignment: _assignment(),
          evaluationContext: FlagsEvaluationContext(targetingKey: key),
          error: null,
        );
      }
      await aggregator.flush();

      final evaluations = _flagEvaluations(
        _evaluationRequests(requests).single,
      );
      expect(evaluations, hasLength(2));
      expect(evaluations.first['targeting_key'], '');
      expect(evaluations.first['evaluation_count'], 2);
      expect(evaluations.last['targeting_key'], 'user-123');
      expect(evaluations.last['evaluation_count'], 1);
    });
  }

  test('reports a missing context as the empty subject', () async {
    final requests = <http.Request>[];
    final aggregator = _aggregator(requests: requests);
    addTearDown(aggregator.shutdown);

    for (final context in <FlagsEvaluationContext?>[
      null,
      FlagsEvaluationContext.empty,
      const FlagsEvaluationContext(targetingKey: ''),
    ]) {
      aggregator.recordEvaluation(
        flagKey: 'checkout.enabled',
        assignment: null,
        evaluationContext: context,
        error: FlagEvaluationError.providerNotReady.code,
      );
    }
    await aggregator.flush();

    final evaluation = _flagEvaluations(
      _evaluationRequests(requests).single,
    ).single;
    expect(evaluation['targeting_key'], '');
    expect(evaluation['evaluation_count'], 3);
  });

  test(
    'distinguishes configured, runtime-default, and error results',
    () async {
      final requests = <http.Request>[];
      final aggregator = _aggregator(requests: requests);
      addTearDown(aggregator.shutdown);

      aggregator.recordEvaluation(
        flagKey: 'configured',
        assignment: _assignment(reason: 'DEFAULT'),
        evaluationContext: const FlagsEvaluationContext(
          targetingKey: 'user-123',
        ),
        error: null,
      );
      aggregator.recordEvaluation(
        flagKey: 'runtime',
        assignment: null,
        evaluationContext: const FlagsEvaluationContext(
          targetingKey: 'user-123',
        ),
        error: null,
      );
      aggregator.recordEvaluation(
        flagKey: 'runtime-missing-id',
        assignment: _assignment(reason: 'DEFAULT', variationKey: ''),
        evaluationContext: const FlagsEvaluationContext(
          targetingKey: 'user-123',
        ),
        error: null,
      );
      aggregator.recordEvaluation(
        flagKey: 'error',
        assignment: _assignment(),
        evaluationContext: const FlagsEvaluationContext(
          targetingKey: 'user-123',
        ),
        error: FlagEvaluationError.typeMismatch.code,
      );

      await aggregator.flush();

      final evaluations = _flagEvaluations(
        _evaluationRequests(requests).single,
      );
      expect(evaluations, hasLength(4));
      final configured = evaluations.singleWhere(
        (evaluation) => (evaluation['flag']! as Map)['key'] == 'configured',
      );
      expect(configured['runtime_default_used'], isNull);
      expect(configured['allocation'], {'key': 'allocation-a'});
      final runtimeDefault = evaluations.singleWhere(
        (evaluation) => (evaluation['flag']! as Map)['key'] == 'runtime',
      );
      expect(runtimeDefault['runtime_default_used'], isTrue);
      expect(runtimeDefault['allocation'], isNull);
      final missingIdDefault = evaluations.singleWhere(
        (evaluation) =>
            (evaluation['flag']! as Map)['key'] == 'runtime-missing-id',
      );
      expect(missingIdDefault['runtime_default_used'], isTrue);
      expect(missingIdDefault['allocation'], isNull);
      expect(missingIdDefault['variant'], isNull);
      expect(
        evaluations.map((evaluation) => evaluation['error']),
        contains(equals({'message': FlagEvaluationError.typeMismatch.code})),
      );
    },
  );

  test(
    'restores failed uploads and merges matching later evaluations',
    () async {
      final requests = <http.Request>[];
      var attempt = 0;
      final aggregator = _aggregator(
        requests: requests,
        httpClient: MockClient((request) async {
          requests.add(request);
          attempt += 1;
          return http.Response('{"ok":true}', attempt == 1 ? 500 : 200);
        }),
      );
      addTearDown(aggregator.shutdown);

      aggregator.recordEvaluation(
        flagKey: 'checkout.enabled',
        assignment: _assignment(),
        evaluationContext: const FlagsEvaluationContext(
          targetingKey: 'user-123',
        ),
        error: null,
      );
      await aggregator.flush();

      aggregator.recordEvaluation(
        flagKey: 'checkout.enabled',
        assignment: _assignment(),
        evaluationContext: const FlagsEvaluationContext(
          targetingKey: 'user-123',
        ),
        error: null,
      );
      await aggregator.flush();

      expect(_evaluationRequests(requests), hasLength(1));
      await Future<void>.delayed(const Duration(milliseconds: 650));
      expect(_evaluationRequests(requests), hasLength(2));
      final resentEvaluation = _flagEvaluations(
        _evaluationRequests(requests).last,
      ).single;
      expect(resentEvaluation['evaluation_count'], 2);
    },
  );

  test('drops non-retryable client error uploads', () async {
    final requests = <http.Request>[];
    final aggregator = _aggregator(
      requests: requests,
      httpClient: MockClient((request) async {
        requests.add(request);
        return http.Response('{"error":"invalid token"}', 403);
      }),
    );
    addTearDown(aggregator.shutdown);

    aggregator.recordEvaluation(
      flagKey: 'checkout.enabled',
      assignment: _assignment(),
      evaluationContext: const FlagsEvaluationContext(targetingKey: 'user-123'),
      error: null,
    );
    await aggregator.flush();
    await aggregator.flush();

    expect(_evaluationRequests(requests), hasLength(1));
  });

  test('auto-flushes when the internal max batch size is reached', () async {
    EvaluationAggregator.maxBatchSize = 1;

    final requests = <http.Request>[];
    final aggregator = _aggregator(requests: requests);
    addTearDown(aggregator.shutdown);

    aggregator.recordEvaluation(
      flagKey: 'checkout.enabled',
      assignment: _assignment(),
      evaluationContext: const FlagsEvaluationContext(targetingKey: 'user-123'),
      error: null,
    );

    await _waitUntil(() => _evaluationRequests(requests).length == 1);
  });

  test('does not send evaluations when tracking is disabled', () async {
    final requests = <http.Request>[];
    final aggregator = _aggregator(requests: requests, trackEvaluations: false);
    addTearDown(aggregator.shutdown);

    aggregator.recordEvaluation(
      flagKey: 'checkout.enabled',
      assignment: _assignment(),
      evaluationContext: const FlagsEvaluationContext(targetingKey: 'user-123'),
      error: null,
    );
    await aggregator.flush();

    expect(_evaluationRequests(requests), isEmpty);
  });

  test('bounds shutdown when an upload does not complete', () async {
    EvaluationAggregator.uploadTimeout = const Duration(milliseconds: 1);

    final requests = <http.Request>[];
    final response = Completer<http.Response>();
    final aggregator = _aggregator(
      requests: requests,
      httpClient: MockClient((request) async {
        requests.add(request);
        return response.future;
      }),
    );

    aggregator.recordEvaluation(
      flagKey: 'checkout.enabled',
      assignment: _assignment(),
      evaluationContext: const FlagsEvaluationContext(targetingKey: 'user-123'),
      error: null,
    );

    await expectLater(
      aggregator.shutdown().timeout(const Duration(seconds: 1)),
      completes,
    );

    expect(response.isCompleted, isFalse);
    expect(_evaluationRequests(requests), hasLength(1));
  });
}

EvaluationAggregator _aggregator({
  required List<http.Request> requests,
  http.Client? httpClient,
  bool trackEvaluations = true,
  Duration flushInterval = const Duration(hours: 1),
  DateTime Function()? dateProvider,
}) {
  final client = httpClient ?? _successClient(requests);
  return EvaluationAggregator(
    FlagsRuntime(
      configuration: DatadogFlagsConfiguration(
        datadogConfig: _datadogConfig(),
        trackEvaluations: trackEvaluations,
        evaluationFlushInterval: flushInterval,
        httpClient: client,
        dateProvider: dateProvider ?? DateTime.now,
      ),
      datadogConfig: _datadogConfig(),
      httpClient: client,
    ),
  );
}

http.Client _successClient(List<http.Request> requests) {
  return MockClient((request) async {
    requests.add(request);
    return http.Response('{"ok":true}', 200);
  });
}

DatadogFlagsConfig _datadogConfig() {
  return const DatadogFlagsConfig(
    clientToken: 'client-token',
    env: 'staging',
    site: DatadogFlagsSite.us1,
    applicationId: 'application-id',
    service: 'shopping-cart',
    version: '1.2.3',
  );
}

FlagAssignment _assignment({
  String reason = 'TARGETING_MATCH',
  String allocationKey = 'allocation-a',
  String variationKey = 'enabled',
}) {
  return FlagAssignment.fromJson({
    'allocationKey': allocationKey,
    'variationKey': variationKey,
    'variationType': 'boolean',
    'variationValue': true,
    'reason': reason,
    'doLog': true,
  });
}

List<http.Request> _evaluationRequests(List<http.Request> requests) {
  return requests
      .where((request) => request.url.path == '/api/v2/flagevaluation')
      .toList();
}

List<Map<String, Object?>> _flagEvaluations(http.Request request) {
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

void _expectIntakeMetadata(
  http.Request request, {
  required String nativeContentType,
}) {
  expect(request.url.queryParameters['ddsource'], datadogFlagsSource);
  if (isWebFlagsIntake) {
    expect(request.headers['Content-Type'], startsWith('text/plain'));
    expect(request.headers['DD-API-KEY'], isNull);
    expect(request.headers['DD-EVP-ORIGIN'], isNull);
    expect(request.headers['DD-EVP-ORIGIN-VERSION'], isNull);
    expect(request.headers['DD-REQUEST-ID'], isNull);
    expect(request.url.queryParameters['dd-api-key'], 'client-token');
    expect(request.url.queryParameters['dd-evp-origin'], datadogFlagsSource);
    expect(
      request.url.queryParameters['dd-evp-origin-version'],
      datadogFlagsSdkVersion,
    );
    expect(request.url.queryParameters['dd-request-id'], isNotEmpty);
    return;
  }

  expect(request.headers['Content-Type'], nativeContentType);
  expect(request.headers['DD-API-KEY'], 'client-token');
  expect(request.headers['DD-EVP-ORIGIN'], datadogFlagsSource);
  expect(request.headers['DD-EVP-ORIGIN-VERSION'], datadogFlagsSdkVersion);
  expect(request.headers['DD-REQUEST-ID'], isNotEmpty);
}

Future<void> _waitUntil(
  bool Function() predicate, {
  Duration timeout = const Duration(seconds: 3),
}) async {
  final deadline = DateTime.now().add(timeout);
  while (!predicate()) {
    if (DateTime.now().isAfter(deadline)) {
      fail('Timed out waiting for condition');
    }
    await Future<void>.delayed(const Duration(milliseconds: 50));
  }
}
