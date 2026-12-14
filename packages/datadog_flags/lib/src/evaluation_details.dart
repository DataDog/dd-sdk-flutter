// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'package:meta/meta.dart';
import 'package:openfeature_dart_client_sdk/openfeature_dart_client_sdk.dart'
    as openfeature;

import 'flags_client.dart';
import 'flags_error.dart';
import 'flags_log.dart';
import 'intake_platform.dart';
import 'split_features.dart';

const datadogEvaluationTimestampMetadata = '__dd_eval_timestamp_ms';
const datadogTelemetryPolicyEvaluationsMetadata =
    '__dd_telemetry_policy.evaluations';
const datadogTelemetryPolicyExposuresMetadata =
    '__dd_telemetry_policy.exposures';
const datadogObserveFullEvaluationDataMetadata =
    '__dd_observe_full_evaluation_data';
const datadogExposureCacheHitMetadata = '__dd_exposure_cache_hit';
const datadogTargetingRuleKeyMetadata = 'targetingRuleKey';
const datadogInternalEvaluationReasonMetadata = '__dd_evaluation_reason';

enum DatadogFlagValueType { boolean, string, integer, double, object }

enum TelemetryDetailLevel {
  none('NONE'),
  anonymous('ANONYMOUS'),
  pseudonymous('PSEUDONYMOUS'),
  full('FULL');

  const TelemetryDetailLevel(this.wireName);

  final String wireName;

  static TelemetryDetailLevel? fromWireName(Object? value) {
    for (final level in values) {
      if (level.wireName == value) return level;
    }
    return null;
  }
}

@immutable
final class TelemetryPolicy {
  final TelemetryDetailLevel evaluations;
  final TelemetryDetailLevel exposures;

  const TelemetryPolicy({
    this.evaluations = TelemetryDetailLevel.full,
    this.exposures = TelemetryDetailLevel.full,
  });
}

@immutable
final class RoutedFeatureMaps {
  final Map<String, Object>? publicHook;
  final Map<String, Object>? exposureEvent;
  final Map<String, Object>? evaluationEvent;

  const RoutedFeatureMaps({
    this.publicHook,
    this.exposureEvent,
    this.evaluationEvent,
  });
}

@immutable
final class DatadogFlagEvaluationDetails<T> {
  final String flagKey;
  final T? value;
  final DatadogFlagValueType? valueType;
  final String? variant;
  final String reason;
  final openfeature.ErrorCode? errorCode;
  final String? errorMessage;
  final int evaluatedAtMs;
  final TelemetryPolicy telemetryPolicy;
  final String? allocationKey;
  final String? targetingRuleKey;
  final int? serialId;
  final bool doLog;
  final bool isPresentInAssignment;
  final bool? exposureCacheHit;
  final RoutedFeatureMaps? features;

  const DatadogFlagEvaluationDetails({
    required this.flagKey,
    this.value,
    this.valueType,
    this.variant,
    required this.reason,
    this.errorCode,
    this.errorMessage,
    required this.evaluatedAtMs,
    required this.telemetryPolicy,
    this.allocationKey,
    this.targetingRuleKey,
    this.serialId,
    required this.doLog,
    required this.isPresentInAssignment,
    this.exposureCacheHit,
    this.features,
  });
}

bool shouldTrackRumEvaluation<T>(DatadogFlagEvaluationDetails<T> details) =>
    details.telemetryPolicy.evaluations != TelemetryDetailLevel.none &&
    details.errorCode == null &&
    details.reason != 'ERROR' &&
    details.isPresentInAssignment &&
    details.variant != null &&
    details.variant!.isNotEmpty &&
    (details.reason != 'DEFAULT' ||
        (details.allocationKey != null && details.allocationKey!.isNotEmpty)) &&
    details.value != null;

TelemetryPolicy readTelemetryPolicy(
  Map<String, Object> metadata, {
  FlagsLogger logger = const FlagsLogger(),
}) {
  final evaluations = _readPolicyCategory(
    metadata,
    datadogTelemetryPolicyEvaluationsMetadata,
    logger,
  );
  final exposures = _readPolicyCategory(
    metadata,
    datadogTelemetryPolicyExposuresMetadata,
    logger,
  );
  return TelemetryPolicy(
    evaluations:
        evaluations ??
        (metadata[datadogObserveFullEvaluationDataMetadata] == true
            ? TelemetryDetailLevel.full
            : TelemetryDetailLevel.pseudonymous),
    exposures: exposures ?? TelemetryDetailLevel.full,
  );
}

Map<String, Object> telemetryPolicyMetadata({
  required bool trackEvaluations,
  required bool trackExposures,
}) => {
  if (!trackEvaluations)
    datadogTelemetryPolicyEvaluationsMetadata:
        TelemetryDetailLevel.none.wireName,
  if (!trackExposures)
    datadogTelemetryPolicyExposuresMetadata: TelemetryDetailLevel.none.wireName,
};

int evaluationTimestamp(DateTime Function() dateProvider) {
  try {
    final timestamp = dateProvider().millisecondsSinceEpoch;
    if (timestamp >= 0) return timestamp;
  } on Object {
    // Fall through to the internal clock. A configurable telemetry clock must
    // not be able to change the evaluation result.
  }
  return DateTime.now().millisecondsSinceEpoch;
}

DatadogFlagEvaluationDetails<T> normalizeOpenFeatureEvaluationDetails<T>(
  openfeature.FlagEvaluationDetails<T> details, {
  openfeature.FlagValueType? requestedValueType,
  DateTime Function() dateProvider = DateTime.now,
  FlagsLogger logger = const FlagsLogger(),
}) => _normalize(
  flagKey: details.flagKey,
  value: details.value,
  variant: details.variant,
  reason: details.reason,
  errorCode: details.errorCode,
  errorMessage: details.errorMessage,
  metadata: details.flagMetadata,
  requestedValueType: requestedValueType,
  dateProvider: dateProvider,
  logger: logger,
);

DatadogFlagEvaluationDetails<T> normalizeNativeEvaluationDetails<T>(
  FlagDetails<T> details, {
  DateTime Function() dateProvider = DateTime.now,
  FlagsLogger logger = const FlagsLogger(),
}) => _normalize(
  flagKey: details.key,
  value: details.value,
  variant: details.variant,
  reason: details.error == null ? details.reason : 'ERROR',
  errorCode: details.error?.openFeatureCode,
  errorMessage: details.errorMessage ?? details.error?.message,
  metadata: details.flagMetadata,
  requestedValueType: null,
  dateProvider: dateProvider,
  logger: logger,
);

DatadogFlagEvaluationDetails<T> _normalize<T>({
  required String flagKey,
  required T value,
  required String? variant,
  required String? reason,
  required openfeature.ErrorCode? errorCode,
  required String? errorMessage,
  required Map<String, Object> metadata,
  required openfeature.FlagValueType? requestedValueType,
  required DateTime Function() dateProvider,
  required FlagsLogger logger,
}) {
  final allocationKey = _readString(
    metadata,
    datadogInternalAllocationKeyMetadata,
    datadogAllocationKeyMetadata,
  );
  // The final OpenFeature result is authoritative. Internal assignment
  // metadata supplies the original reason only when OpenFeature reports the
  // cached provenance marker or no reason at all.
  final sourceReason = reason == null || reason == 'CACHED'
      ? _readString(metadata, datadogInternalEvaluationReasonMetadata) ?? reason
      : reason;
  final resolvedReason = errorCode == null
      ? sourceReason ?? 'UNKNOWN'
      : 'ERROR';
  final succeeded = errorCode == null && resolvedReason != 'ERROR';
  return DatadogFlagEvaluationDetails(
    flagKey: flagKey,
    value: value,
    valueType: _readValueType<T>(metadata, value, requestedValueType),
    variant: variant,
    reason: resolvedReason,
    errorCode: errorCode,
    errorMessage: errorMessage,
    evaluatedAtMs:
        _readTimestamp(metadata[datadogEvaluationTimestampMetadata]) ??
        evaluationTimestamp(dateProvider),
    telemetryPolicy: readTelemetryPolicy(metadata, logger: logger),
    allocationKey: allocationKey,
    targetingRuleKey: _readString(metadata, datadogTargetingRuleKeyMetadata),
    serialId: _readInteger(metadata[datadogSerialIdMetadata]),
    doLog:
        _readBoolean(
          metadata,
          datadogInternalDoLogMetadata,
          datadogDoLogMetadata,
        ) ??
        false,
    isPresentInAssignment: succeeded && variant != null,
    exposureCacheHit: _readBoolean(metadata, datadogExposureCacheHitMetadata),
    features: _readFeatures(metadata),
  );
}

TelemetryDetailLevel? _readPolicyCategory(
  Map<String, Object> metadata,
  String key,
  FlagsLogger logger,
) {
  if (!metadata.containsKey(key)) return null;
  final level = TelemetryDetailLevel.fromWireName(metadata[key]);
  if (level != null) return level;
  logger.warning('Invalid telemetry policy category; disabling category.');
  return TelemetryDetailLevel.none;
}

String? _readString(Map<String, Object> metadata, String key, [String? other]) {
  final value = metadata[key];
  if (value is String) return value;
  final fallback = other == null ? null : metadata[other];
  return fallback is String ? fallback : null;
}

bool? _readBoolean(Map<String, Object> metadata, String key, [String? other]) {
  final value = metadata[key];
  if (value is bool) return value;
  final fallback = other == null ? null : metadata[other];
  return fallback is bool ? fallback : null;
}

int? _readInteger(Object? value) {
  if (value is int && (!isWebFlagsIntake || value.abs() <= 9007199254740991)) {
    return value;
  }
  if (value is double &&
      value.isFinite &&
      value == value.truncateToDouble() &&
      value.abs() <= 9007199254740991) {
    return value.toInt();
  }
  return null;
}

int? _readTimestamp(Object? value) {
  final timestamp = _readInteger(value);
  return timestamp != null && timestamp >= 0 ? timestamp : null;
}

DatadogFlagValueType _readValueType<T>(
  Map<String, Object> metadata,
  Object? value,
  openfeature.FlagValueType? requestedValueType,
) {
  final requested = switch (requestedValueType) {
    openfeature.FlagValueType.boolean => DatadogFlagValueType.boolean,
    openfeature.FlagValueType.string => DatadogFlagValueType.string,
    openfeature.FlagValueType.integer => DatadogFlagValueType.integer,
    openfeature.FlagValueType.double => DatadogFlagValueType.double,
    openfeature.FlagValueType.structure => DatadogFlagValueType.object,
    null => null,
  };
  if (requested != null) return requested;
  final configured = metadata[datadogVariationTypeMetadata];
  return switch (configured) {
    'boolean' => DatadogFlagValueType.boolean,
    'string' => DatadogFlagValueType.string,
    'integer' => DatadogFlagValueType.integer,
    'float' => DatadogFlagValueType.double,
    'number' => _readNumberValueType<T>(value),
    'object' => DatadogFlagValueType.object,
    _ => _readRuntimeValueType<T>(value),
  };
}

DatadogFlagValueType _readRuntimeValueType<T>(Object? value) {
  if (value is num) return _readNumberValueType<T>(value);
  return switch (value) {
    bool() => DatadogFlagValueType.boolean,
    String() => DatadogFlagValueType.string,
    _ => DatadogFlagValueType.object,
  };
}

DatadogFlagValueType _readNumberValueType<T>(Object? value) {
  if (T == int) return DatadogFlagValueType.integer;
  if (T == double) return DatadogFlagValueType.double;
  return value is int
      ? DatadogFlagValueType.integer
      : DatadogFlagValueType.double;
}

RoutedFeatureMaps? _readFeatures(Map<String, Object> metadata) {
  final publicHook = _validFeatureValues(
    splitFeaturesFromMetadata(metadata, SplitFeatureDestination.hook),
  );
  final exposureEvent = _validFeatureValues(
    splitFeaturesFromMetadata(metadata, SplitFeatureDestination.exposure),
  );
  final evaluationEvent = _validFeatureValues(
    splitFeaturesFromMetadata(metadata, SplitFeatureDestination.evaluation),
  );
  if (publicHook.isEmpty && exposureEvent.isEmpty && evaluationEvent.isEmpty) {
    return null;
  }
  return RoutedFeatureMaps(
    publicHook: publicHook.isEmpty ? null : publicHook,
    exposureEvent: exposureEvent.isEmpty ? null : exposureEvent,
    evaluationEvent: evaluationEvent.isEmpty ? null : evaluationEvent,
  );
}

Map<String, Object> _validFeatureValues(Map<String, Object> features) =>
    Map.unmodifiable({
      for (final entry in features.entries)
        if (entry.value is String ||
            entry.value is bool ||
            (entry.value is num && (entry.value as num).isFinite))
          entry.key: entry.value,
    });

extension on FlagEvaluationError {
  openfeature.ErrorCode get openFeatureCode => switch (this) {
    FlagEvaluationError.providerNotReady =>
      openfeature.ErrorCode.providerNotReady,
    FlagEvaluationError.flagNotFound => openfeature.ErrorCode.flagNotFound,
    FlagEvaluationError.typeMismatch => openfeature.ErrorCode.typeMismatch,
    FlagEvaluationError.general => openfeature.ErrorCode.general,
  };

  String get message => 'Datadog flag evaluation failed with $code.';
}
