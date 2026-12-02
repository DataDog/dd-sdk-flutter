// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

// Legacy API compatibility coverage.
// ignore_for_file: deprecated_member_use

import 'dart:convert';

import 'package:datadog_flags/datadog_flags.dart';
import 'package:http/http.dart' as http;
import 'package:http/testing.dart';
import 'package:openfeature_dart_client_sdk/openfeature_dart_client_sdk.dart';
import 'package:openfeature_dart_client_sdk/openfeature_dart_client_sdk_experimental.dart'
    show createIsolatedOpenFeatureAPI;
import 'package:test/test.dart';

void main() {
  const optedOutContext = FlagsEvaluationContext(
    targetingKey: 'user',
    attributes: {FlagsEvaluationContext.evaluationTelemetryOptOutKey: true},
  );

  for (final lifecycle in ['client shutdown', 'sdk disable']) {
    test('retained no-op client drops the opt-out after $lifecycle', () async {
      final sdk = DatadogFlags();
      addTearDown(sdk.disable);
      await sdk.enable(
        configuration: const DatadogFlagsConfiguration(
          enableEvaluationTelemetryOptOutParameter: true,
        ),
      );
      final client = sdk.sharedClient();
      await client.initialize(optedOutContext);
      expect(
        client
            .getBooleanDetails(key: 'b', defaultValue: false)
            .evaluationTelemetryOptedOut,
        isTrue,
      );
      await (lifecycle == 'client shutdown'
          ? client.shutdown()
          : sdk.disable());
      expect(
        client
            .getBooleanDetails(key: 'b', defaultValue: false)
            .evaluationTelemetryOptedOut,
        isFalse,
      );
    });
  }

  for (final (name, evaluate, errorCode)
      in <
        (
          String,
          FlagEvaluationDetails<Object> Function(OpenFeatureClient),
          ErrorCode,
        )
      >[
        (
          'structure type mismatch',
          (client) => client.getStructureDetails('flag', const {}),
          ErrorCode.typeMismatch,
        ),
        (
          'structure flag not found',
          (client) => client.getStructureDetails('missing', const {}),
          ErrorCode.flagNotFound,
        ),
        (
          'boolean flag not found',
          (client) => client.getBooleanDetails('missing', false),
          ErrorCode.flagNotFound,
        ),
        (
          'integer type mismatch',
          (client) => client.getIntegerDetails('flag', 0),
          ErrorCode.typeMismatch,
        ),
      ]) {
    test('provider $name result carries the opt-out metadata', () async {
      final api = createIsolatedOpenFeatureAPI();
      addTearDown(api.shutdown);
      await api.setEvaluationContextAndWait(
        EvaluationContext(
          targetingKey: 'user',
          attributes: const {
            FlagsEvaluationContext.evaluationTelemetryOptOutKey: true,
          },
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
              if (!request.url.path.contains('precompute')) {
                return http.Response('{}', 202);
              }
              return http.Response(
                jsonEncode({
                  'data': {
                    'attributes': {
                      'flags': {
                        'flag': {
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
                200,
              );
            }),
          ),
        ),
      );
      final details = evaluate(api.getClient());
      expect(details.errorCode, errorCode);
      expect(
        details.flagMetadata[DatadogProvider.evaluationTelemetryOptOutMetadata],
        isTrue,
      );
    });
  }
}
