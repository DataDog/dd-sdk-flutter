// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'dart:async';

import 'assignment.dart';
import 'evaluation_aggregator.dart';
import 'evaluation_context.dart';
import 'evaluation_details.dart';
import 'exposure_logger.dart';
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

  /// Whether [shutdown] also shuts down the exposure logger and aggregator.
  ///
  /// When false, the caller owns them and must shut them down.
  final bool _ownsTelemetry;

  /// Whether this client records evaluations in [_evaluationAggregator].
  ///
  /// When false, the aggregator never sees this client's evaluations, even
  /// when evaluation tracking is on for the SDK.
  final bool _trackEvaluations;

  DefaultDatadogFlagsClient({
    required this.name,
    required FlagsRepository repository,
    required ExposureLogger exposureLogger,
    required EvaluationAggregator evaluationAggregator,
    bool ownsTelemetry = true,
    bool trackEvaluations = true,
  }) : _repository = repository,
       _exposureLogger = exposureLogger,
       _evaluationAggregator = evaluationAggregator,
       _ownsTelemetry = ownsTelemetry,
       _trackEvaluations = trackEvaluations;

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
    final resolution = resolveDeferringExposure(
      key: key,
      defaultValue: defaultValue,
      requestedType: requestedType,
      valueGuard: valueGuard,
      objectValueTransform: objectValueTransform,
    );
    resolution.exposure?.record();
    return resolution.details;
  }

  /// Evaluates a flag without recording its exposure.
  ///
  /// The returned exposure is non-null for a successful evaluation of an
  /// allocation that logs exposures. The caller records it once the whole
  /// evaluation has succeeded.
  ({FlagDetails<T> details, PendingExposure? exposure})
  resolveDeferringExposure<T>({
    required String key,
    required T defaultValue,
    required FlagVariationType requestedType,
    bool Function(Object?)? valueGuard,
    Object? Function(Object?)? objectValueTransform,
  }) {
    PendingExposure? exposure;
    final details = _resolve(
      key: key,
      defaultValue: defaultValue,
      requestedType: requestedType,
      valueGuard: valueGuard,
      objectValueTransform: objectValueTransform,
      onSuccess: (assignment, context) {
        if (assignment.doLog) {
          exposure = PendingExposure._(
            _exposureLogger,
            key,
            assignment,
            context,
          );
        }
      },
    );
    return (details: details, exposure: exposure);
  }

  FlagDetails<T> _resolve<T>({
    required String key,
    required T defaultValue,
    required FlagVariationType requestedType,
    bool Function(Object?)? valueGuard,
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
    final context = _repository.context;
    if (context == null) {
      _recordEvaluation(
        flagKey: key,
        assignment: null,
        evaluationContext: null,
        error: FlagEvaluationError.providerNotReady.code,
      );
      return FlagDetails(
        key: key,
        value: defaultValue,
        error: FlagEvaluationError.providerNotReady,
        flagMetadata: _evaluationMetadata(observeFullEvaluationData: false),
      );
    }

    final assignment = _repository.flagAssignment(key);
    // Capture before telemetry invokes application-provided callbacks, which
    // may synchronously clear the repository.
    final restoredFromStore = _repository.isRestoredFromStore;
    final evaluationMetadata = _evaluationMetadata(
      observeFullEvaluationData: _repository.observeFullEvaluationData,
    );
    if (assignment == null) {
      _recordEvaluation(
        flagKey: key,
        assignment: null,
        evaluationContext: context,
        error: FlagEvaluationError.flagNotFound.code,
      );
      return FlagDetails(
        key: key,
        value: defaultValue,
        error: FlagEvaluationError.flagNotFound,
        flagMetadata: evaluationMetadata,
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
      _recordEvaluation(
        flagKey: key,
        assignment: assignment,
        evaluationContext: context,
        error: FlagEvaluationError.typeMismatch.code,
      );
      return FlagDetails(
        key: key,
        value: defaultValue,
        error: FlagEvaluationError.typeMismatch,
        flagMetadata: evaluationMetadata,
      );
    }

    onSuccess(assignment, context);
    _recordEvaluation(
      flagKey: key,
      assignment: assignment,
      evaluationContext: context,
      error: null,
    );

    return FlagDetails(
      key: key,
      value: resolvedValue as T,
      variant: assignment.variationKey,
      reason: restoredFromStore ? 'CACHED' : assignment.reason,
      flagMetadata: {
        ...evaluationMetadata,
        datadogAllocationKeyMetadata: assignment.allocationKey,
        datadogDoLogMetadata: assignment.doLog,
        datadogVariationTypeMetadata: assignment.variationType.wireName,
        datadogInternalAllocationKeyMetadata: assignment.allocationKey,
        datadogInternalDoLogMetadata: assignment.doLog,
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

  void _recordEvaluation({
    required String flagKey,
    required FlagAssignment? assignment,
    required FlagsEvaluationContext? evaluationContext,
    required String? error,
  }) {
    if (!_trackEvaluations) return;
    _evaluationAggregator.recordEvaluation(
      flagKey: flagKey,
      assignment: assignment,
      evaluationContext: evaluationContext,
      error: error,
    );
  }
}

/// An exposure that is recorded only after its evaluation succeeds.
final class PendingExposure {
  final ExposureLogger _logger;
  final String flagKey;
  final FlagAssignment assignment;
  final FlagsEvaluationContext evaluationContext;

  PendingExposure._(
    this._logger,
    this.flagKey,
    this.assignment,
    this.evaluationContext,
  );

  /// Records the exposure and returns whether it was already recorded.
  bool record() => _logger.logExposure(
    flagKey: flagKey,
    assignment: assignment,
    evaluationContext: evaluationContext,
  );
}
