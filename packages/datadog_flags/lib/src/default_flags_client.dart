// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'dart:async';

import 'assignment.dart';
import 'dependency_evaluation.dart';
import 'evaluation_aggregator.dart';
import 'evaluation_context.dart';
import 'evaluation_details.dart';
import 'exposure_logger.dart';
import 'extended_evaluation_details.dart';
import 'flag_telemetry_processor.dart';
import 'flags_client.dart';
import 'flags_error.dart';
import 'flags_repository.dart';
import 'json_value.dart';
import 'split_features.dart';

class DefaultDatadogFlagsClient
    implements DatadogFlagsClient, DatadogFlagsClientLifecycle {
  static final Object _typeMismatch = Object();
  bool isShutdown = false;

  Object? get lastLoadError => _repository.lastLoadError;

  @override
  final String name;
  final FlagsRepository _repository;
  final ExposureLogger _exposureLogger;
  final EvaluationAggregator _evaluationAggregator;
  late final FlagTelemetryProcessor telemetryProcessor = FlagTelemetryProcessor(
    _evaluationAggregator,
    _exposureLogger,
  );

  /// Whether [shutdown] also shuts down the exposure logger and aggregator.
  ///
  /// When false, the caller owns them and must shut them down.
  final bool _ownsTelemetry;

  DefaultDatadogFlagsClient({
    required this.name,
    required FlagsRepository repository,
    required ExposureLogger exposureLogger,
    required EvaluationAggregator evaluationAggregator,
    bool ownsTelemetry = true,
  }) : _repository = repository,
       _exposureLogger = exposureLogger,
       _evaluationAggregator = evaluationAggregator,
       _ownsTelemetry = ownsTelemetry;

  void cancelPendingLoad() => _repository.cancelPendingLoad();

  @override
  DatadogFlagsClientStatus get status => _repository.status;

  @override
  Stream<DatadogFlagsClientStatus> get statusChanges =>
      _repository.statusChanges;

  @override
  FlagsEvaluationContext? get evaluationContext => _repository.context;

  @override
  Future<void> initialize(FlagsEvaluationContext context) async {
    if (isShutdown) {
      throw StateError('This client is shut down. Create a new client.');
    }
    await _repository.initialize(context);
  }

  @override
  FlagDetails<bool> getBooleanDetails({
    required String key,
    required bool defaultValue,
  }) {
    return getDetails(
      key: key,
      defaultValue: defaultValue,
      requestedType: FlagVariationType.boolean,
    );
  }

  @override
  FlagDetails<String> getStringDetails({
    required String key,
    required String defaultValue,
  }) {
    return getDetails(
      key: key,
      defaultValue: defaultValue,
      requestedType: FlagVariationType.string,
    );
  }

  @override
  FlagDetails<int> getIntegerDetails({
    required String key,
    required int defaultValue,
  }) {
    return getDetails(
      key: key,
      defaultValue: defaultValue,
      requestedType: FlagVariationType.integer,
    );
  }

  @override
  FlagDetails<double> getDoubleDetails({
    required String key,
    required double defaultValue,
  }) {
    return getDetails(
      key: key,
      defaultValue: defaultValue,
      requestedType: FlagVariationType.float,
    );
  }

  @override
  FlagDetails<Object?> getObjectDetails({
    required String key,
    required Object? defaultValue,
  }) {
    return getDetails(
      key: key,
      defaultValue: defaultValue,
      requestedType: FlagVariationType.object,
    );
  }

  @override
  Future<void> shutdown() async {
    isShutdown = true;
    await _repository.dispose();
    if (_ownsTelemetry) {
      await Future.wait([
        _evaluationAggregator.shutdown(),
        _exposureLogger.shutdown(),
      ]);
    }
  }

  @override
  Future<void> reset() async {
    await _repository.reset();
  }

  FlagDetails<T> getDetails<T>({
    required String key,
    required T defaultValue,
    required FlagVariationType requestedType,
    bool Function(Object?)? valueGuard,
    Object? Function(Object?)? objectValueTransform,
  }) {
    FlagsEvaluationContext? evaluationContext;
    final details = resolveDeferringTelemetry(
      key: key,
      defaultValue: defaultValue,
      requestedType: requestedType,
      valueGuard: valueGuard,
      onEvaluationContext: (context) => evaluationContext = context,
      objectValueTransform: objectValueTransform,
    );
    if (!isShutdown) {
      final normalized = normalizeNativeEvaluationDetails(details);
      telemetryProcessor.process(
        rehydrateEvaluationDetails(normalized, details.flagMetadata),
        evaluationContext,
      );
    }
    return details;
  }

  /// Evaluates a flag and captures its non-mutating exposure-cache verdict.
  FlagDetails<T> resolveDeferringTelemetry<T>({
    required String key,
    required T defaultValue,
    required FlagVariationType requestedType,
    bool Function(Object?)? valueGuard,
    void Function(FlagsEvaluationContext?)? onEvaluationContext,
    Object? Function(Object?)? objectValueTransform,
  }) {
    final evaluationContext = _repository.context;
    onEvaluationContext?.call(evaluationContext);
    FlagAssignment? exposureAssignment;
    FlagsEvaluationContext? exposureContext;
    var details = _resolve(
      key: key,
      defaultValue: defaultValue,
      requestedType: requestedType,
      evaluationContext: evaluationContext,
      valueGuard: valueGuard,
      objectValueTransform: objectValueTransform,
      onSuccess: (assignment, context) {
        if (assignment.doLog) {
          exposureAssignment = assignment;
          exposureContext = context;
        }
      },
    );
    final context = exposureContext;
    if (exposureAssignment != null && context != null) {
      final verdict = _exposureLogger.cacheVerdict(
        details: normalizeNativeEvaluationDetails(details),
        evaluationContext: context,
      );
      details = FlagDetails(
        key: details.key,
        value: details.value,
        variant: details.variant,
        reason: details.reason,
        error: details.error,
        errorMessage: details.errorMessage,
        flagMetadata: {
          ...details.flagMetadata,
          datadogExposureCacheHitMetadata: ?verdict,
        },
      );
    }
    return details;
  }

  FlagDetails<T> _resolve<T>({
    required String key,
    required T defaultValue,
    required FlagVariationType requestedType,
    bool Function(Object?)? valueGuard,
    required FlagsEvaluationContext? evaluationContext,
    Object? Function(Object?)? objectValueTransform,
    required void Function(FlagAssignment, FlagsEvaluationContext) onSuccess,
  }) {
    if (isShutdown) {
      return FlagDetails(
        key: key,
        value: defaultValue,
        error: FlagEvaluationError.providerNotReady,
        flagMetadata: _evaluationMetadata(observeFullEvaluationData: false),
      );
    }
    final context = evaluationContext;
    if (context == null) {
      return FlagDetails(
        key: key,
        value: defaultValue,
        error: FlagEvaluationError.providerNotReady,
        flagMetadata: _evaluationMetadata(observeFullEvaluationData: false),
      );
    }

    final resolution = _repository.flagResolution(key);
    final assignment = resolution.assignment;
    // Capture before telemetry invokes application-provided callbacks, which
    // may synchronously clear the repository.
    final restoredFromStore = _repository.isRestoredFromStore;
    final evaluationMetadata = _evaluationMetadata(
      observeFullEvaluationData: _repository.observeFullEvaluationData,
    );
    final dependencyMetadata = _dependencyMetadata(
      evaluationMetadata,
      resolution,
      context,
    );
    if (resolution.failure case final failure?) {
      return FlagDetails(
        key: key,
        value: defaultValue,
        reason: failure.reason,
        error: _flagEvaluationError(failure.errorCode),
        errorMessage: failure.errorMessage,
        flagMetadata: dependencyMetadata,
      );
    }
    if (assignment == null) {
      return FlagDetails(
        key: key,
        value: defaultValue,
        error: FlagEvaluationError.flagNotFound,
        flagMetadata: dependencyMetadata,
      );
    }

    final variationValue = assignment.variationValue;
    final assignmentType = assignment.variationType;
    final resolvedValue = switch (requestedType) {
      FlagVariationType.boolean
          when assignmentType == FlagVariationType.boolean =>
        variationValue,
      FlagVariationType.string
          when assignmentType == FlagVariationType.string =>
        variationValue,
      FlagVariationType.integer
          when (assignmentType == FlagVariationType.integer ||
                  assignmentType == FlagVariationType.number) &&
              variationValue is int =>
        variationValue,
      FlagVariationType.float
          when (assignmentType == FlagVariationType.float ||
                  assignmentType == FlagVariationType.number) &&
              variationValue is num =>
        variationValue.toDouble(),
      FlagVariationType.object
          when assignmentType == FlagVariationType.object =>
        (objectValueTransform ?? sanitizeJsonValue)(variationValue),
      _ => _typeMismatch,
    };

    if (identical(resolvedValue, _typeMismatch) ||
        (valueGuard != null && !valueGuard(resolvedValue))) {
      return FlagDetails(
        key: key,
        value: defaultValue,
        error: FlagEvaluationError.typeMismatch,
        flagMetadata: dependencyMetadata,
      );
    }

    onSuccess(assignment, context);
    return FlagDetails(
      key: key,
      value: resolvedValue as T,
      variant: assignment.variationKey,
      reason: restoredFromStore ? 'CACHED' : assignment.reason,
      flagMetadata: {
        ...dependencyMetadata,
        datadogAllocationKeyMetadata: assignment.allocationKey,
        datadogDoLogMetadata: assignment.doLog,
        datadogVariationTypeMetadata: assignment.variationType.wireName,
        datadogInternalAllocationKeyMetadata: assignment.allocationKey,
        datadogInternalDoLogMetadata: assignment.doLog,
        datadogInternalEvaluationReasonMetadata: assignment.reason,
        datadogSerialIdMetadata: ?assignment.serialId,
        ...assignment.features.toFlagMetadata(),
      },
    );
  }

  Map<String, Object> _evaluationMetadata({
    required bool observeFullEvaluationData,
  }) => {
    datadogEvaluationTimestampMetadata: evaluationTimestamp(
      _repository.dateProvider,
    ),
    datadogObserveFullEvaluationDataMetadata: observeFullEvaluationData,
  };

  Map<String, Object> _dependencyMetadata(
    Map<String, Object> metadata,
    FlagResolutionData resolution,
    FlagsEvaluationContext context,
  ) {
    if (resolution.dependencies.isEmpty) return metadata;
    final encoded = encodeExtendedEvaluationDetailsWire(
      dependencyWireFromResolution(
        resolution: resolution,
        evaluationContext: context,
        exposureLogger: _exposureLogger,
      ),
    );
    return encoded == null
        ? metadata
        : {...metadata, datadogExtendedEvaluationDetailsMetadata: encoded};
  }
}

FlagEvaluationError _flagEvaluationError(String code) => switch (code) {
  'PROVIDER_NOT_READY' => FlagEvaluationError.providerNotReady,
  'FLAG_NOT_FOUND' => FlagEvaluationError.flagNotFound,
  'TYPE_MISMATCH' => FlagEvaluationError.typeMismatch,
  _ => FlagEvaluationError.general,
};
