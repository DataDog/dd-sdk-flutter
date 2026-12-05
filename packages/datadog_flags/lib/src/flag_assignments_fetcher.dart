// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'dart:convert';

import 'package:http/http.dart' as http;

import 'assignment.dart';
import 'datadog_flags_config.dart';
import 'flags_configuration.dart';
import 'evaluation_context.dart';
import 'flag_key_obfuscation.dart';
import 'flag_selection.dart';
import 'flags_error.dart';
import 'flags_log.dart';
import 'precompute_request.dart';
import 'precompute_response.dart';
import 'split_features.dart';

class FlagAssignmentsFetcher {
  final DatadogFlagsConfig datadogConfig;
  final DatadogFlagsConfiguration configuration;
  final http.Client httpClient;
  final UnknownDestinationWarnings _unknownDestinations;

  /// Canonical selection sent with every request, or null when none is sent.
  final FlagSelection? flagSelection;

  FlagAssignmentsFetcher({
    required this.datadogConfig,
    required this.configuration,
    required this.httpClient,
    FlagsLogger logger = const FlagsLogger(),
    FlagSelectionDropLog? dropLog,
  }) : _unknownDestinations = UnknownDestinationWarnings(logger),
       flagSelection = resolveFlagSelection(
         configuration.flagSelection,
         logger,
         dropLog: dropLog,
       );

  Future<PrecomputedAssignments> fetch(
    FlagsEvaluationContext evaluationContext, {
    Future<void>? abortTrigger,
  }) async {
    final baseEndpoint =
        configuration.customFlagsEndpoint ??
        datadogConfig.flagsEndpoint().replace(path: '/precompute-assignments');
    final endpoint = baseEndpoint.replace(
      queryParameters: {
        ...baseEndpoint.queryParametersAll,
        'cap_dependent-flags-variant-key': const ['v1'],
      },
    );
    final http.Response response;
    try {
      final request =
          http.AbortableRequest('POST', endpoint, abortTrigger: abortTrigger)
            ..headers.addAll(_headers())
            ..body = jsonEncode(
              PrecomputeRequest.fromContext(
                datadogConfig: datadogConfig,
                evaluationContext: evaluationContext,
                flagSelection: flagSelection,
              ).toJson(),
            );
      response = await http.Response.fromStream(await httpClient.send(request));
    } catch (error) {
      throw FlagsException.networkError(
        'Failed to fetch flag assignments.',
        cause: error,
      );
    }

    if (response.statusCode < 200 || response.statusCode >= 300) {
      throw FlagsException.networkError(
        'Unexpected flag assignments response status ${response.statusCode}.',
      );
    }

    try {
      final decoded = PrecomputeResponse.fromJson(
        _asObject(jsonDecode(response.body), 'response'),
      );
      final attributes = decoded.data.attributes;
      for (final assignment in attributes.flags.values) {
        _unknownDestinations.check(assignment.features);
      }
      return PrecomputedAssignments(
        flags: attributes.flags,
        flagEvaluationErrors: attributes.flagEvaluationErrors,
        createdAt: attributes.createdAt,
        environment: attributes.environment,
        obfuscation: attributes.obfuscation,
        observeFullEvaluationData: attributes.observeFullEvaluationData,
        flagSelectionIgnoredReason: flagSelection == null
            ? null
            : flagSelectionIgnoredReason(response.headers),
      );
    } catch (error) {
      throw FlagsException.invalidResponse(
        'Failed to decode flag assignments response: $error',
        cause: error,
      );
    }
  }

  Map<String, String> _headers() {
    return {
      'Content-Type': 'application/vnd.api+json',
      // Avoid adding a header that a web proxy's CORS policy may reject.
      if (configuration.customFlagsEndpoint == null)
        'X-DD-FEATURE-FLAGS-CAPABILITIES':
            (supportedFlagsCapabilities
                    .map((capability) => capability.wireName)
                    .toList()
                  ..sort())
                .join(','),
      'dd-client-token': datadogConfig.clientToken,
      'dd-application-id': ?datadogConfig.applicationId,
      ...?configuration.customFlagsHeaders,
    };
  }
}

Map<String, Object?> _asObject(Object? value, String name) {
  if (value is Map) {
    return Map<String, Object?>.from(value);
  }
  throw FormatException('$name must be a JSON object');
}
