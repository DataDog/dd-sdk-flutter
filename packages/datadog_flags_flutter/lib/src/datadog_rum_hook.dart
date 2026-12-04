// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'package:datadog_flags/datadog_flags.dart';
import 'package:datadog_flags/datadog_flags_internal.dart';
import 'package:datadog_flutter_plugin/datadog_flutter_plugin.dart';
import 'package:openfeature_dart_client_sdk/openfeature_dart_client_sdk.dart';

/// Adds successful OpenFeature evaluations to the active Datadog RUM view.
///
/// Skips evaluations for which [DatadogProvider.isTrackedEvaluation] is
/// false, which are those of a provider created with `trackEvaluations: false`.
///
/// Register with [OpenFeatureAPI.addHooks] and register again after shutdown.
/// Client hooks apply only to that client object; [OpenFeatureAPI.getClient]
/// returns a new client on each call.
final class DatadogRumHook extends HookAdapter {
  final DatadogSdk _sdk;

  /// Uses [sdk], or the default Datadog Flutter SDK instance.
  DatadogRumHook({DatadogSdk? sdk}) : _sdk = sdk ?? DatadogSdk.instance;

  @override
  void finallyAfter(
    HookContext context,
    FlagEvaluationDetails<Object> details,
    HookHints hints,
  ) {
    if (!DatadogProvider.isTrackedEvaluation(details)) return;
    final root = normalizeOpenFeatureEvaluationDetails(
      details,
      requestedValueType: context.flagValueType,
    );
    final extended = rehydrateEvaluationDetails(root, details.flagMetadata);
    final rootSucceeded = root.errorCode == null && root.reason != 'ERROR';
    if (!rootSucceeded) return;
    for (final normalized in [...extended.parentEvaluations, extended.root]) {
      if (!shouldTrackRumEvaluation(normalized)) continue;
      if (normalized.value case final value?) {
        try {
          _sdk.rum?.addFeatureFlagEvaluation(normalized.flagKey, value);
        } on Object {
          // Telemetry failures must not affect the evaluation or later records.
        }
      }
    }
  }
}
