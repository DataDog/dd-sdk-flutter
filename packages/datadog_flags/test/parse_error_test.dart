// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'dart:convert';
import 'package:datadog_flags/datadog_flags.dart';
import 'package:datadog_flags/src/intake_platform.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:mocktail/mocktail.dart';
import 'package:openfeature_dart_client_sdk/openfeature_dart_client_sdk.dart'
    as of;
import 'package:openfeature_dart_client_sdk/openfeature_dart_client_sdk_experimental.dart'
    show createIsolatedOpenFeatureAPI;
import 'package:test/test.dart';

class _FakeData extends Fake implements FlagsData {}

class _Store extends Mock implements DatadogFlagsStore {
  String? content;
  _Store() {
    when(() => read(any())).thenAnswer(
      (_) async => content == null
          ? null
          : FlagsData.fromJson(jsonDecode(content!) as Map<String, Object?>),
    );
    when(() => write(any(), any())).thenAnswer((invocation) async {
      content = jsonEncode(
        (invocation.positionalArguments[1] as FlagsData).toJson(),
      );
    });
    when(() => delete(any())).thenAnswer((_) async {
      content = null;
    });
  }
}

void main() {
  registerFallbackValue(_FakeData());
  for (final restored in [false, true]) {
    for (final doLog in [false, true]) {
      for (final shape in ['unsupported', 'non-map']) {
        for (final structure in [false, true]) {
          test(
            'PARSE_ERROR restored=$restored doLog=$doLog shape=$shape structure=$structure',
            () async {
              final store = _Store();
              final requests = <http.Request>[];
              var offline = false;
              final flags = <String, Object?>{
                'good': {
                  'allocationKey': 'a',
                  'variationKey': 'on',
                  'variationType': 'boolean',
                  'variationValue': true,
                  'reason': 'TARGETING_MATCH',
                  'doLog': doLog,
                },
                'bad': shape == 'non-map'
                    ? false
                    : {
                        'allocationKey': 'a',
                        'variationKey': 'on',
                        'variationType': 'future',
                        'variationValue': true,
                        'reason': 'TARGETING_MATCH',
                        'doLog': doLog,
                      },
              };
              final config = DatadogFlagsConfiguration(
                datadogConfig: const DatadogFlagsConfig(
                  clientToken: 'review',
                  env: 'test',
                  site: DatadogFlagsSite.us1,
                ),
                store: store,
                httpClient: MockClient((request) async {
                  requests.add(request);
                  if (request.url.path == '/precompute-assignments') {
                    return http.Response(
                      offline
                          ? '{}'
                          : jsonEncode({
                              'data': {
                                'attributes': {'flags': flags},
                              },
                            }),
                      offline ? 500 : 200,
                      headers: {
                        'content-type': 'application/json; charset=utf-8',
                      },
                    );
                  }
                  return http.Response('{}', 202);
                }),
              );
              var api = createIsolatedOpenFeatureAPI();
              Future<void> start() async {
                await api.setEvaluationContextAndWait(
                  of.EvaluationContext(targetingKey: 'subject'),
                );
                await api.setProviderAndWait(
                  DatadogProvider.fromConfiguration(config),
                );
              }

              await start();
              if (restored) {
                await api.shutdown();
                expect(store.content, isNotEmpty);
                offline = true;
                requests.clear();
                api = createIsolatedOpenFeatureAPI();
                await start();
              }
              addTearDown(() => api.shutdown());
              final client = api.getClient();
              final details = structure
                  ? client.getStructureDetails('bad', <String, Object?>{
                      'fallback': true,
                    })
                  : client.getBooleanDetails('bad', false);
              expect(details.value, structure ? {'fallback': true} : false);
              expect(details.errorCode, of.ErrorCode.parseError);
              expect(details.reason, 'ERROR');
              expect(details.variant, isNull);
              expect(client.getBooleanValue('good', false), isTrue);
              expect(
                client.getBooleanDetails('absent', false).errorCode,
                of.ErrorCode.flagNotFound,
              );
              await api.shutdown();
              final events = <dynamic>[
                for (final r in requests)
                  if (r.url.path == '/api/v2/flagevaluation')
                    ...isWebFlagsIntake
                        ? LineSplitter.split(r.body).map(jsonDecode)
                        : jsonDecode(r.body)['flagEvaluations'] as List,
              ];
              final bad = events.singleWhere((e) => e['flag']['key'] == 'bad');
              expect(bad['error'], {'message': 'PARSE_ERROR'});
              expect(bad['runtime_default_used'], isTrue);
              expect(bad.containsKey('allocation'), isFalse);
              expect(bad.containsKey('variant'), isFalse);
              expect(bad.containsKey('features'), isFalse);
              final exposures = <dynamic>[
                for (final r in requests)
                  if (r.url.path == '/api/v2/exposures')
                    ...LineSplitter.split(r.body).map(jsonDecode),
              ];
              expect(
                exposures.where((e) => e['flag']['key'] == 'bad'),
                isEmpty,
              );
            },
          );
        }
      }
    }
  }
}
