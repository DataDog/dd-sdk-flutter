// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'package:http/http.dart' as http;
import 'package:meta/meta.dart';

import 'datadog_flags_config.dart';
import 'datadog_openfeature_provider.dart';
import 'flags_client.dart';
import 'flag_selection.dart';
import 'flags_error.dart';
import 'flags_store.dart';

/// Runtime configuration for Datadog feature flag clients.
@immutable
final class DatadogFlagsConfiguration {
  /// Default wall-clock budget for loading assignments.
  static const defaultInitializationTimeout = Duration(seconds: 5);

  /// Default interval for aggregating and sending flag evaluation telemetry.
  static const defaultEvaluationFlushInterval = Duration(seconds: 10);

  /// Smallest supported flag evaluation telemetry flush interval.
  static const minEvaluationFlushInterval = Duration(seconds: 1);

  /// Largest supported flag evaluation telemetry flush interval.
  static const maxEvaluationFlushInterval = Duration(seconds: 60);

  /// Overrides the precompute assignments endpoint.
  ///
  /// Custom endpoints do not receive automatic capability headers.
  /// To opt in, add `X-DD-FEATURE-FLAGS-CAPABILITIES` through [customFlagsHeaders].
  /// For web clients, the endpoint must also allow this header in CORS.
  final Uri? customFlagsEndpoint;

  /// Additional headers sent with precompute assignment requests.
  final Map<String, String>? customFlagsHeaders;

  /// Wall-clock budget for loading assignments.
  ///
  /// If initialization is still active, the SDK stops waiting when Dart runs
  /// the timeout timer. Synchronous work can block the Dart isolate, so the
  /// wait can be longer than this value. [DatadogFlagsClient.initialize]
  /// completes with [FlagsInitializationTimeoutException] when the timeout
  /// expires.
  ///
  /// This value is one budget for the complete initialization operation. The
  /// SDK does not restart it for each stage. It includes loading stored
  /// assignments, encoding the request, fetching assignments, reading the
  /// response body, decoding JSON, making assignments available for evaluation,
  /// and storing assignments. It does not change the HTTP client's timeout. The
  /// assignment operation continues after this timeout and can make assignments
  /// available when it completes.
  ///
  /// The OpenFeature provider requires a positive timeout of at most 20 seconds.
  /// It applies this budget to initialization, each context change, and each refresh.
  ///
  /// For legacy clients, the timeout applies only to the first
  /// [DatadogFlagsClient.initialize] call for each client, and its size is not
  /// limited. A `null`, zero, or negative value disables it. If a later call
  /// supersedes the first call, only the first call remains bounded by this timeout.
  final Duration? initializationTimeout;

  /// Overrides the exposure intake endpoint.
  final Uri? customExposureEndpoint;

  /// Whether successful evaluations should emit exposure telemetry.
  final bool trackExposures;

  /// Overrides the flag evaluation intake endpoint.
  final Uri? customEvaluationEndpoint;

  /// Whether evaluations should be aggregated and sent to intake.
  final bool trackEvaluations;

  final Duration _evaluationFlushInterval;

  /// HTTP client used for assignments and telemetry.
  ///
  /// When omitted, [DatadogFlags] creates and owns a default client.
  final http.Client? httpClient;

  /// Datadog organization, environment, and site configuration.
  final DatadogFlagsConfig? datadogConfig;

  /// Optional assignment store used to seed startup from the last known data.
  final DatadogFlagsStore? store;

  /// Clock used for timestamps in stored assignments and telemetry.
  final DateTime Function() dateProvider;

  /// Loads only the flags that match these tags or key patterns.
  ///
  /// Every client created with this configuration uses the selection. Stored
  /// assignments fetched under a different selection are not restored: after
  /// the selection the SDK sends is added, changed, or removed, a client
  /// starts without stored assignments until its next successful fetch. See
  /// [FlagSelection] for the matching rules, limits, and fallbacks.
  ///
  /// The SDK reports a selection the server ignored through the
  /// `DD-Flag-Selection-Ignored` response header. On web, a
  /// [customFlagsEndpoint] proxy must forward this header and list it in
  /// `Access-Control-Expose-Headers`; otherwise the full configuration still
  /// loads, but the SDK logs nothing.
  ///
  /// When omitted, every flag is loaded.
  final FlagSelection? flagSelection;

  /// Age under which a client uses recent assignments and sends no request.
  ///
  /// On initialization and on each context change, the client looks for
  /// assignments for exactly the same evaluation context: first the
  /// assignments it holds, then the assignments in [store]. If these
  /// assignments were fetched less than [refetchAfter] ago, the client uses
  /// them as ready and does not request assignments. Otherwise it requests
  /// assignments as usual.
  ///
  /// Stored assignments match only the same client token, site, environment,
  /// application ID, [customFlagsEndpoint], and [customFlagsHeaders].
  ///
  /// The age counts from [FlagsData.date]. Assignments with a date in the
  /// future are always requested again. The client does not refresh
  /// assignments in the background and does not start a refetch timer.
  ///
  /// While assignments are younger than this age, initializing again with the
  /// same context does not update them. [DatadogProvider.refresh] always
  /// requests assignments. After a strict load fails for the current context,
  /// the next load for that context always requests assignments.
  ///
  /// [DatadogProvider] creates a client for each context change, so it finds
  /// recent assignments only in [store]. Without a store, this option has no
  /// effect for the provider.
  ///
  /// The default, [Duration.zero], always requests assignments. Negative
  /// values also always request assignments.
  final Duration refetchAfter;

  /// Creates SDK runtime configuration.
  const DatadogFlagsConfiguration({
    this.customFlagsEndpoint,
    this.customFlagsHeaders,
    this.initializationTimeout = defaultInitializationTimeout,
    this.customExposureEndpoint,
    this.trackExposures = true,
    this.customEvaluationEndpoint,
    this.trackEvaluations = true,
    Duration evaluationFlushInterval = defaultEvaluationFlushInterval,
    this.httpClient,
    this.datadogConfig,
    this.store,
    this.dateProvider = DateTime.now,
    this.flagSelection,
    this.refetchAfter = Duration.zero,
  }) : _evaluationFlushInterval = evaluationFlushInterval;

  /// Flush interval coerced to the same 1s-60s bounds used by the iOS and
  /// Android Flags SDKs.
  Duration get evaluationFlushInterval {
    if (_evaluationFlushInterval < minEvaluationFlushInterval) {
      return minEvaluationFlushInterval;
    }
    if (_evaluationFlushInterval > maxEvaluationFlushInterval) {
      return maxEvaluationFlushInterval;
    }
    return _evaluationFlushInterval;
  }
}
