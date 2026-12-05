// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'dart:convert';

import 'package:meta/meta.dart';
import 'package:openfeature_dart_client_sdk/openfeature_dart_client_sdk.dart'
    as openfeature;

import 'evaluation_details.dart';
import 'dependency_evaluation.dart';
import 'evaluation_context.dart';
import 'exposure_logger.dart';
import 'flags_log.dart';
import 'intake_platform.dart';
import 'split_features.dart';

const datadogExtendedEvaluationDetailsMetadata =
    '__dd_extended_evaluation_details';
const extendedEvaluationDetailsVersion = 1;
const maxExtendedEvaluationParents = 64;
const maxExtendedEvaluationBytes = 64 * 1024;

@immutable
final class RoutedFeatureWireEntry {
  final String key;
  final Object value;

  const RoutedFeatureWireEntry({required this.key, required this.value});
}

@immutable
final class RoutedFeaturesWire {
  final List<RoutedFeatureWireEntry> values;
  final List<int>? publicHook;
  final List<int>? exposureEvent;
  final List<int>? evaluationEvent;

  const RoutedFeaturesWire({
    required this.values,
    this.publicHook,
    this.exposureEvent,
    this.evaluationEvent,
  });
}

@immutable
final class ParentEvaluationDetailsWire {
  final String flagKey;
  final Object? value;
  final DatadogFlagValueType? valueType;
  final String? variant;
  final String reason;
  final openfeature.ErrorCode? errorCode;
  final String? sanitizedErrorMessage;
  final String? allocationKey;
  final String? targetingRuleKey;
  final int? serialId;
  final bool doLog;
  final bool isPresentInAssignment;
  final bool? exposureCacheHit;
  final RoutedFeaturesWire? features;

  const ParentEvaluationDetailsWire({
    required this.flagKey,
    this.value,
    this.valueType,
    this.variant,
    required this.reason,
    this.errorCode,
    this.sanitizedErrorMessage,
    this.allocationKey,
    this.targetingRuleKey,
    this.serialId,
    required this.doLog,
    required this.isPresentInAssignment,
    this.exposureCacheHit,
    this.features,
  });
}

@immutable
final class ExtendedEvaluationDetailsWire {
  final int version;
  final List<ParentEvaluationDetailsWire> parentEvaluations;

  const ExtendedEvaluationDetailsWire({
    this.version = extendedEvaluationDetailsVersion,
    required this.parentEvaluations,
  });
}

@immutable
final class ExtendedEvaluationDetails<T> {
  final DatadogFlagEvaluationDetails<T> root;
  final List<DatadogFlagEvaluationDetails<Object?>> parentEvaluations;

  ExtendedEvaluationDetails({
    required this.root,
    required List<DatadogFlagEvaluationDetails<Object?>> parentEvaluations,
  }) : parentEvaluations = List.unmodifiable(parentEvaluations);
}

/// Builds the compact wire parents from one typed UFC dependency trace.
///
/// The UFC itself is schema-validated. This conversion only resolves exposure
/// cache verdicts and translates typed assignments into the transport shape.
ExtendedEvaluationDetailsWire dependencyWireFromResolution({
  required FlagResolutionData resolution,
  required FlagsEvaluationContext evaluationContext,
  required ExposureLogger exposureLogger,
}) => ExtendedEvaluationDetailsWire(
  parentEvaluations: [
    for (final dependency in resolution.dependencies)
      _wireParent(dependency, evaluationContext, exposureLogger),
  ],
);

ParentEvaluationDetailsWire _wireParent(
  ResolvedDependencyEvaluation dependency,
  FlagsEvaluationContext context,
  ExposureLogger exposureLogger,
) {
  final assignment = dependency.assignment;
  if (assignment == null) {
    return ParentEvaluationDetailsWire(
      flagKey: dependency.flagKey,
      reason: 'ERROR',
      errorCode: _decodeErrorCode(dependency.errorCode ?? 'GENERAL'),
      sanitizedErrorMessage: dependency.errorMessage,
      doLog: false,
      isPresentInAssignment: false,
    );
  }
  final valueType = switch (assignment.variationType.wireName) {
    'boolean' => DatadogFlagValueType.boolean,
    'string' => DatadogFlagValueType.string,
    'integer' => DatadogFlagValueType.integer,
    'float' || 'number' => DatadogFlagValueType.double,
    _ => DatadogFlagValueType.object,
  };
  final serialId = assignment.serialId;
  final portableSerialId = serialId == null || _isPortableInteger(serialId)
      ? serialId
      : null;
  final provisional = DatadogFlagEvaluationDetails<Object?>(
    flagKey: dependency.flagKey,
    value: assignment.variationValue,
    valueType: valueType,
    variant: assignment.variationKey,
    reason: assignment.reason,
    evaluatedAtMs: 0,
    telemetryPolicy: const TelemetryPolicy(),
    allocationKey: assignment.allocationKey,
    serialId: portableSerialId,
    doLog: assignment.doLog,
    isPresentInAssignment: dependency.isPresentInAssignment,
  );
  return ParentEvaluationDetailsWire(
    flagKey: dependency.flagKey,
    value: assignment.variationValue,
    valueType: valueType,
    variant: assignment.variationKey,
    reason: assignment.reason,
    allocationKey: assignment.allocationKey,
    serialId: portableSerialId,
    doLog: assignment.doLog,
    isPresentInAssignment: dependency.isPresentInAssignment,
    exposureCacheHit: exposureLogger.cacheVerdict(
      details: provisional,
      evaluationContext: context,
    ),
    features: _wireFeatures(assignment.features),
  );
}

RoutedFeaturesWire? _wireFeatures(List<SplitFeature> features) {
  if (features.isEmpty) return null;
  final publicHook = <int>[];
  final exposure = <int>[];
  final evaluation = <int>[];
  final values = <RoutedFeatureWireEntry>[];
  for (final feature in features) {
    final index = values.length;
    values.add(RoutedFeatureWireEntry(key: feature.key, value: feature.value));
    if (feature.routesTo(SplitFeatureDestination.hook)) publicHook.add(index);
    if (feature.routesTo(SplitFeatureDestination.exposure)) {
      exposure.add(index);
    }
    if (feature.routesTo(SplitFeatureDestination.evaluation)) {
      evaluation.add(index);
    }
  }
  return RoutedFeaturesWire(
    values: List.unmodifiable(values),
    publicHook: publicHook.isEmpty ? null : List.unmodifiable(publicHook),
    exposureEvent: exposure.isEmpty ? null : List.unmodifiable(exposure),
    evaluationEvent: evaluation.isEmpty ? null : List.unmodifiable(evaluation),
  );
}

/// Encodes one compact parent envelope, or returns null when it exceeds the
/// portable bounds.
String? encodeExtendedEvaluationDetailsWire(
  ExtendedEvaluationDetailsWire wire,
) {
  if (wire.version != extendedEvaluationDetailsVersion ||
      wire.parentEvaluations.length > maxExtendedEvaluationParents ||
      !wire.parentEvaluations.every(_isEncodableParent)) {
    return null;
  }
  late final String encoded;
  try {
    encoded = jsonEncode({
      'v': wire.version,
      'p': wire.parentEvaluations.map(_encodeParent).toList(),
    });
  } on JsonUnsupportedObjectError {
    // Object flag values are returned by reference today. If an application
    // mutates one to contain a non-JSON value, omit parent telemetry without
    // changing the usable root evaluation.
    return null;
  }
  return utf8.encode(encoded).length <= maxExtendedEvaluationBytes
      ? encoded
      : null;
}

bool _isEncodableParent(ParentEvaluationDetailsWire parent) =>
    parent.serialId == null || _isPortableInteger(parent.serialId!);

Map<String, Object?> _encodeParent(ParentEvaluationDetailsWire parent) => {
  'k': parent.flagKey,
  if (parent.value != null) 'v': parent.value,
  if (parent.valueType != null) 't': parent.valueType!.name,
  if (parent.variant != null) 'vr': parent.variant,
  'r': parent.reason,
  if (parent.errorCode != null) 'ec': _errorCodeName(parent.errorCode!),
  if (parent.sanitizedErrorMessage != null) 'em': parent.sanitizedErrorMessage,
  if (parent.allocationKey != null) 'a': parent.allocationKey,
  if (parent.targetingRuleKey != null) 'tr': parent.targetingRuleKey,
  if (parent.serialId != null) 's': parent.serialId,
  'l': parent.doLog,
  'p': parent.isPresentInAssignment,
  if (parent.exposureCacheHit != null) 'c': parent.exposureCacheHit,
  if (parent.features != null) 'f': _encodeFeatures(parent.features!),
};

Map<String, Object?> _encodeFeatures(RoutedFeaturesWire features) => {
  'v': [
    for (final entry in features.values) {'k': entry.key, 'v': entry.value},
  ],
  if (features.publicHook != null) 'h': features.publicHook,
  if (features.exposureEvent != null) 'x': features.exposureEvent,
  if (features.evaluationEvent != null) 'e': features.evaluationEvent,
};

/// Combines a normalized root and its metadata into one runtime details object.
/// Invalid parent data never changes the usable root.
ExtendedEvaluationDetails<T> rehydrateEvaluationDetails<T>(
  DatadogFlagEvaluationDetails<T> root,
  Map<String, Object> metadata, {
  FlagsLogger logger = const FlagsLogger(),
}) {
  final encoded = metadata[datadogExtendedEvaluationDetailsMetadata];
  if (encoded == null) {
    return ExtendedEvaluationDetails(root: root, parentEvaluations: const []);
  }
  if (encoded is! String ||
      utf8.encode(encoded).length > maxExtendedEvaluationBytes) {
    _warn(logger, 'Invalid extended evaluation details; dropping parents.');
    return ExtendedEvaluationDetails(root: root, parentEvaluations: const []);
  }

  Object? decoded;
  try {
    decoded = jsonDecode(encoded);
  } on FormatException {
    _warn(logger, 'Invalid extended evaluation details; dropping parents.');
    return ExtendedEvaluationDetails(root: root, parentEvaluations: const []);
  }
  if (decoded is! Map<String, Object?> ||
      decoded['v'] != extendedEvaluationDetailsVersion ||
      decoded['p'] is! List<Object?>) {
    _warn(logger, 'Unknown extended evaluation details; dropping parents.');
    return ExtendedEvaluationDetails(root: root, parentEvaluations: const []);
  }
  final rawParents = decoded['p']! as List<Object?>;
  if (rawParents.length > maxExtendedEvaluationParents) {
    _warn(logger, 'Invalid extended evaluation details; dropping parents.');
    return ExtendedEvaluationDetails(root: root, parentEvaluations: const []);
  }

  var warnedAboutFeatures = false;
  final parents = <DatadogFlagEvaluationDetails<Object?>>[];
  for (final rawParent in rawParents) {
    final parent = _decodeParent(
      rawParent,
      root,
      onInvalidFeature: () {
        if (warnedAboutFeatures) return;
        warnedAboutFeatures = true;
        _warn(logger, 'Invalid routed feature data; skipping lookup.');
      },
    );
    if (parent == null) {
      _warn(logger, 'Invalid parent evaluation details; dropping parent.');
    } else {
      parents.add(parent);
    }
  }
  return ExtendedEvaluationDetails(root: root, parentEvaluations: parents);
}

DatadogFlagEvaluationDetails<Object?>? _decodeParent<T>(
  Object? raw,
  DatadogFlagEvaluationDetails<T> root, {
  required void Function() onInvalidFeature,
}) {
  if (raw is! Map<String, Object?>) return null;
  final flagKey = raw['k'];
  final reason = raw['r'];
  final doLog = raw['l'];
  final isPresent = raw['p'];
  if (flagKey is! String ||
      reason is! String ||
      doLog is! bool ||
      isPresent is! bool) {
    return null;
  }

  final value = _optionalValue(raw, 'v');
  if (!value.valid) return null;
  final valueType = _optionalValueType(raw, 't');
  if (!valueType.valid) return null;
  final variant = _optional<String>(raw, 'vr');
  final error = _optionalErrorCode(raw, 'ec');
  final errorMessage = _optional<String>(raw, 'em');
  final allocation = _optional<String>(raw, 'a');
  final targetingRule = _optional<String>(raw, 'tr');
  final serial = _optionalInteger(raw, 's');
  final cacheHit = _optional<bool>(raw, 'c');
  if (!variant.valid ||
      !error.valid ||
      !errorMessage.valid ||
      !allocation.valid ||
      !targetingRule.valid ||
      !serial.valid ||
      !cacheHit.valid) {
    return null;
  }

  return DatadogFlagEvaluationDetails<Object?>(
    flagKey: flagKey,
    value: value.value,
    valueType: valueType.value,
    variant: variant.value,
    reason: reason,
    errorCode: error.value,
    errorMessage: errorMessage.value,
    evaluatedAtMs: root.evaluatedAtMs,
    telemetryPolicy: root.telemetryPolicy,
    allocationKey: allocation.value,
    targetingRuleKey: targetingRule.value,
    serialId: serial.value,
    doLog: doLog,
    isPresentInAssignment: isPresent,
    exposureCacheHit: cacheHit.value,
    features: _decodeFeatures(raw['f'], onInvalidFeature),
  );
}

RoutedFeatureMaps? _decodeFeatures(
  Object? raw,
  void Function() onInvalidFeature,
) {
  if (raw == null) return null;
  if (raw is! Map<String, Object?>) {
    onInvalidFeature();
    return null;
  }
  final values = raw['v'];
  final publicHook = _lookupFeatures(values, raw['h'], onInvalidFeature);
  final exposure = _lookupFeatures(values, raw['x'], onInvalidFeature);
  final evaluation = _lookupFeatures(values, raw['e'], onInvalidFeature);
  if (publicHook == null && exposure == null && evaluation == null) return null;
  return RoutedFeatureMaps(
    publicHook: publicHook,
    exposureEvent: exposure,
    evaluationEvent: evaluation,
  );
}

Map<String, Object>? _lookupFeatures(
  Object? rawValues,
  Object? rawIndices,
  void Function() onInvalidFeature,
) {
  if (rawIndices == null) return null;
  if (rawValues is! List<Object?> || rawIndices is! List<Object?>) {
    onInvalidFeature();
    return null;
  }
  final result = <String, Object>{};
  for (final rawIndex in rawIndices) {
    if (rawIndex is! int || rawIndex < 0 || rawIndex >= rawValues.length) {
      onInvalidFeature();
      continue;
    }
    final rawEntry = rawValues[rawIndex];
    if (rawEntry is! Map<String, Object?> ||
        rawEntry['k'] is! String ||
        !_isFeatureValue(rawEntry['v'])) {
      onInvalidFeature();
      continue;
    }
    result[rawEntry['k']! as String] = rawEntry['v']!;
  }
  return result.isEmpty ? null : Map.unmodifiable(result);
}

bool _isFeatureValue(Object? value) =>
    value is String || value is bool || (value is num && value.isFinite);

({bool valid, Object? value}) _optionalValue(
  Map<String, Object?> raw,
  String key,
) {
  if (!raw.containsKey(key) || raw[key] == null) {
    return (valid: true, value: null);
  }
  return (valid: true, value: raw[key]);
}

({bool valid, DatadogFlagValueType? value}) _optionalValueType(
  Map<String, Object?> raw,
  String key,
) {
  if (!raw.containsKey(key) || raw[key] == null) {
    return (valid: true, value: null);
  }
  final value = raw[key];
  if (value is! String) return (valid: false, value: null);
  for (final type in DatadogFlagValueType.values) {
    if (type.name == value) return (valid: true, value: type);
  }
  return (valid: false, value: null);
}

({bool valid, T? value}) _optional<T>(Map<String, Object?> raw, String key) {
  if (!raw.containsKey(key) || raw[key] == null) {
    return (valid: true, value: null);
  }
  final value = raw[key];
  return value is T ? (valid: true, value: value) : (valid: false, value: null);
}

({bool valid, int? value}) _optionalInteger(
  Map<String, Object?> raw,
  String key,
) {
  if (!raw.containsKey(key) || raw[key] == null) {
    return (valid: true, value: null);
  }
  final value = raw[key];
  if (value is int && _isPortableInteger(value)) {
    return (valid: true, value: value);
  }
  if (value is double &&
      value.isFinite &&
      value == value.truncateToDouble() &&
      value.abs() <= 9007199254740991) {
    return (valid: true, value: value.toInt());
  }
  return (valid: false, value: null);
}

bool _isPortableInteger(int value) =>
    !isWebFlagsIntake || value.abs() <= 9007199254740991;

({bool valid, openfeature.ErrorCode? value}) _optionalErrorCode(
  Map<String, Object?> raw,
  String key,
) {
  if (!raw.containsKey(key) || raw[key] == null) {
    return (valid: true, value: null);
  }
  final value = raw[key];
  if (value is! String) return (valid: false, value: null);
  return (valid: true, value: _decodeErrorCode(value));
}

String _errorCodeName(openfeature.ErrorCode error) => switch (error) {
  openfeature.ErrorCode.providerNotReady => 'PROVIDER_NOT_READY',
  openfeature.ErrorCode.flagNotFound => 'FLAG_NOT_FOUND',
  openfeature.ErrorCode.parseError => 'PARSE_ERROR',
  openfeature.ErrorCode.typeMismatch => 'TYPE_MISMATCH',
  openfeature.ErrorCode.targetingKeyMissing => 'TARGETING_KEY_MISSING',
  openfeature.ErrorCode.invalidContext => 'INVALID_CONTEXT',
  openfeature.ErrorCode.providerFatal => 'PROVIDER_FATAL',
  openfeature.ErrorCode.general => 'GENERAL',
};

openfeature.ErrorCode _decodeErrorCode(String value) => switch (value) {
  'PROVIDER_NOT_READY' => openfeature.ErrorCode.providerNotReady,
  'FLAG_NOT_FOUND' => openfeature.ErrorCode.flagNotFound,
  'PARSE_ERROR' => openfeature.ErrorCode.parseError,
  'TYPE_MISMATCH' => openfeature.ErrorCode.typeMismatch,
  'TARGETING_KEY_MISSING' => openfeature.ErrorCode.targetingKeyMissing,
  'INVALID_CONTEXT' => openfeature.ErrorCode.invalidContext,
  'PROVIDER_FATAL' => openfeature.ErrorCode.providerFatal,
  'GENERAL' => openfeature.ErrorCode.general,
  _ => openfeature.ErrorCode.general,
};

void _warn(FlagsLogger logger, String message) {
  try {
    logger.warning(message);
  } on Object {
    // Diagnostics must not affect evaluation.
  }
}
