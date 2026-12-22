// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'dart:async';
import 'dart:convert';

import 'package:datadog_flags/datadog_flags.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openfeature_dart_client_sdk/openfeature_dart_client_sdk.dart';
import 'package:openfeature_dart_client_sdk/openfeature_dart_client_sdk_experimental.dart'
    show createIsolatedOpenFeatureAPI;
import 'package:test/test.dart';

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

void main() {
  late OpenFeatureAPI api;
  late List<bool> tracked;
  late int evaluationCount;
  late int assignmentRequests;
  // Holds the assignment request with this number until completed.
  late int heldRequest;
  late Completer<void> requestHeld;
  late Completer<void> release;
  late Map<String, int> statuses;

  setUp(() {
    api = createIsolatedOpenFeatureAPI();
    tracked = [];
    evaluationCount = 0;
    assignmentRequests = 0;
    heldRequest = 0;
    requestHeld = Completer<void>();
    release = Completer<void>();
    statuses = {};
  });

  tearDown(() {
    if (!release.isCompleted) release.complete();
  });

  http.Client httpClient() => MockClient((request) async {
    if (request.url.path == '/evaluations') {
      for (final line in request.body.split('\n').where((l) => l.isNotEmpty)) {
        final decoded = jsonDecode(line) as Map<String, Object?>;
        final events = decoded['flagEvaluations'] as List? ?? [decoded];
        for (final event in events.cast<Map<String, Object?>>()) {
          evaluationCount += event['evaluation_count']! as int;
        }
      }
      return http.Response('{}', 202);
    }
    if (request.url.path != '/assignments') return http.Response('{}', 202);
    final number = ++assignmentRequests;
    final subject =
        (jsonDecode(request.body) as Map<String, Object?>)['data']!
            as Map<String, Object?>;
    final key =
        ((subject['attributes']! as Map<String, Object?>)['subject']!
                as Map<String, Object?>)['targeting_key']
            as String?;
    if (number == heldRequest) {
      requestHeld.complete();
      await release.future;
    }
    return http.Response(
      jsonEncode({
        'data': {
          'attributes': {
            'flags': {
              'enabled': {
                'allocationKey': 'allocation',
                'variationKey': 'on',
                'variationType': 'boolean',
                'variationValue': true,
                'reason': 'TARGETING_MATCH',
                'doLog': false,
              },
            },
          },
        },
      }),
      number == heldRequest ? statuses[key] ?? 200 : 200,
    );
  });

  Future<OpenFeatureClient> start(EvaluationContext context) async {
    await api.setEvaluationContextAndWait(context);
    await api.setProviderAndWait(
      DatadogProvider.fromConfiguration(
        DatadogFlagsConfiguration(
          datadogConfig: const DatadogFlagsConfig(
            clientToken: 'local-test-token',
            env: 'local-test',
            site: DatadogFlagsSite.us1,
          ),
          customFlagsEndpoint: Uri.parse('https://flags.test/assignments'),
          customExposureEndpoint: Uri.parse('https://flags.test/exposures'),
          customEvaluationEndpoint: Uri.parse('https://flags.test/evaluations'),
          enableEvaluationTelemetryOptOutParameter: true,
          httpClient: httpClient(),
        ),
      ),
    );
    return api.getClient()..addHooks([_TrackedEvaluationHook(tracked)]);
  }

  EvaluationContext context(String subject, bool optedOut, bool strict) =>
      EvaluationContext(
        targetingKey: subject,
        attributes: {
          FlagsEvaluationContext.evaluationTelemetryOptOutKey: optedOut,
          if (strict) strictContextSwitchingAttribute: true,
        },
      );

  for (final strict in [false, true]) {
    for (final (from, to) in [(false, true), (true, false)]) {
      for (final (load, status) in [
        ('pending', null),
        ('failed with 400', 400),
        ('failed with 503', 503),
        ('successful', 200),
      ]) {
        test('same-subject change $from -> $to applies at once, load $load, '
            'strict: $strict', () async {
          final client = await start(context('A', from, strict));
          heldRequest = assignmentRequests + 1;
          statuses['A'] = status ?? 200;
          final change = api
              .setEvaluationContextAndWait(context('A', to, strict))
              .then<Object?>((_) => null, onError: (Object error) => error);
          await requestHeld.future;
          if (status != null) {
            release.complete();
            await change;
          }

          final details = client.getBooleanDetails('enabled', false);
          expect(tracked.single, !to);
          if (!release.isCompleted) release.complete();
          await change;
          await api.shutdown();
          final counted = !to && details.errorCode == null;
          expect(evaluationCount, counted ? 1 : 0);
        });
      }
    }
  }

  test(
    'same-subject opt-out applies to a reactivated retained runtime',
    () async {
      final client = await start(context('A', false, false));
      heldRequest = assignmentRequests + 1;
      statuses['B'] = 400;
      final toB = api
          .setEvaluationContextAndWait(context('B', false, false))
          .then<Object?>((_) => null, onError: (Object error) => error);
      await requestHeld.future;
      release.complete();
      await toB;

      heldRequest = assignmentRequests + 1;
      requestHeld = Completer<void>();
      release = Completer<void>();
      final backToA = api
          .setEvaluationContextAndWait(context('A', true, false))
          .then<Object?>((_) => null, onError: (Object error) => error);
      await requestHeld.future;

      final details = client.getBooleanDetails('enabled', false);
      expect(details.value, isTrue);
      expect(tracked.single, isFalse);
      release.complete();
      await backToA;
      await api.shutdown();
      expect(evaluationCount, 0);
    },
  );
}
