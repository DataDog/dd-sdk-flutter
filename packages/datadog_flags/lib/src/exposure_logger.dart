// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'dart:async';
import 'dart:convert';

import 'package:meta/meta.dart';

import 'assignment.dart';
import 'evaluation_details.dart';
import 'evaluation_context.dart';
import 'flags_runtime.dart';
import 'intake_request.dart';
import 'json_value.dart';
import 'split_features.dart';

class ExposureLogger {
  static const Duration defaultUploadTimeout = Duration(seconds: 15);

  @visibleForTesting
  static Duration uploadTimeout = defaultUploadTimeout;

  final FlagsRuntime runtime;
  final Map<_ExposureCacheKey, _ExposureCacheValue> _loggedAssignments = {};
  final List<Map<String, Object?>> _pendingExposures = [];
  Future<bool>? _uploadInFlight;
  Future<void>? _shutdownInFlight;
  Timer? _flushTimer;
  bool _shutdownDrainActive = false;
  final UploadBackoff _backoff = UploadBackoff();

  ExposureLogger(this.runtime);

  /// Returns the evaluation-time exposure cache verdict without mutating it.
  ///
  /// Null means this evaluation is not an exposure candidate. A false verdict
  /// is the only value that may later admit an exposure.
  bool? cacheVerdict({
    required DatadogFlagEvaluationDetails<Object?> details,
    required FlagsEvaluationContext evaluationContext,
  }) {
    if (!details.doLog ||
        !details.isPresentInAssignment ||
        details.allocationKey == null ||
        details.variant == null) {
      return null;
    }
    final cacheKey = _ExposureCacheKey(
      targetingKey: evaluationContext.targetingKey,
      flagKey: details.flagKey,
    );
    return _loggedAssignments[cacheKey] ==
        _ExposureCacheValue.ofDetails(details);
  }

  /// Admits an evaluation whose immutable evaluation-time verdict was a miss.
  ///
  /// This deliberately does not re-read the cache. Concurrent misses may both
  /// emit, which is preferable to coupling correctness to mutable cache state.
  void admitExposure({
    required DatadogFlagEvaluationDetails<Object?> details,
    required FlagsEvaluationContext evaluationContext,
  }) {
    final allocationKey = details.allocationKey;
    final variant = details.variant;
    if (!details.doLog ||
        !details.isPresentInAssignment ||
        allocationKey == null ||
        variant == null) {
      return;
    }
    final cacheKey = _ExposureCacheKey(
      targetingKey: evaluationContext.targetingKey,
      flagKey: details.flagKey,
    );
    _loggedAssignments[cacheKey] = _ExposureCacheValue.ofDetails(details);
    if (!runtime.configuration.trackExposures) return;
    _pendingExposures.add(
      _buildDetailsExposureEvent(details, evaluationContext),
    );
    _scheduleFlush();
  }

  /// Records an exposure of [assignment] in the exposure cache and, when
  /// exposure tracking is on, queues it for Datadog.
  ///
  /// Returns whether the subject was already exposed. The cache records even
  /// when exposure tracking is off, so exposure hooks keep correct verdicts.
  bool logExposure({
    required String flagKey,
    required FlagAssignment assignment,
    required FlagsEvaluationContext evaluationContext,
  }) {
    if (!assignment.doLog) {
      return false;
    }

    final cacheKey = _ExposureCacheKey(
      targetingKey: evaluationContext.targetingKey,
      flagKey: flagKey,
    );
    final cacheValue = _ExposureCacheValue.of(assignment);
    if (_loggedAssignments[cacheKey] == cacheValue) {
      return true;
    }
    _loggedAssignments[cacheKey] = cacheValue;

    if (!runtime.configuration.trackExposures) {
      return false;
    }
    _pendingExposures.add(
      _buildExposureEvent(
        flagKey: flagKey,
        assignment: assignment,
        evaluationContext: evaluationContext,
      ),
    );
    _scheduleFlush();
    return false;
  }

  Future<void> shutdown() {
    _flushTimer?.cancel();
    _flushTimer = null;

    final shutdownInFlight = _shutdownInFlight;
    if (shutdownInFlight != null) {
      return shutdownInFlight;
    }

    late final Future<void> shutdownOperation;
    shutdownOperation = _shutdownDrain().whenComplete(() {
      if (identical(_shutdownInFlight, shutdownOperation)) {
        _shutdownInFlight = null;
      }
    });
    _shutdownInFlight = shutdownOperation;
    return shutdownOperation;
  }

  Future<void> _shutdownDrain() async {
    _shutdownDrainActive = true;
    try {
      final activeUpload = _uploadInFlight;
      final activeSucceeded = await activeUpload ?? true;
      if (!activeSucceeded) return;
      await _uploadPendingExposures(rescheduleOnFailure: false);
    } finally {
      _shutdownDrainActive = false;
    }
  }

  Future<void> _flushPendingExposures({
    required bool rescheduleOnFailure,
  }) async {
    if (_backoff.remaining > Duration.zero) {
      _scheduleFlushAfter(_backoff.remaining);
      return;
    }
    if (_uploadInFlight != null) {
      _scheduleRetryFlush();
      return;
    }

    await _uploadPendingExposures(rescheduleOnFailure: rescheduleOnFailure);
  }

  Future<bool> _uploadPendingExposures({required bool rescheduleOnFailure}) {
    final activeUpload = _uploadInFlight;
    if (activeUpload != null) {
      return activeUpload;
    }

    if (_pendingExposures.isEmpty) {
      return Future.value(true);
    }

    final exposures = List<Map<String, Object?>>.from(_pendingExposures);
    _pendingExposures.clear();

    late final Future<bool> uploadOperation;
    uploadOperation =
        _sendExposures(
          exposures,
          rescheduleOnFailure: rescheduleOnFailure,
        ).whenComplete(() {
          if (identical(_uploadInFlight, uploadOperation)) {
            _uploadInFlight = null;
          }
        });
    _uploadInFlight = uploadOperation;
    return uploadOperation;
  }

  Future<bool> _sendExposures(
    List<Map<String, Object?>> exposures, {
    required bool rescheduleOnFailure,
  }) async {
    final body = exposures.map(jsonEncode).join('\n');
    final request = buildFlagsIntakeRequest(
      endpoint: _exposureEndpoint(),
      clientToken: runtime.datadogConfig.clientToken,
      nativeContentType: 'text/plain;charset=UTF-8',
      nativeBodyBuilder: () => body,
      webBodyBuilder: () => body,
    );
    try {
      final response = await runtime.httpClient
          .post(request.endpoint, headers: request.headers, body: request.body)
          .timeout(uploadTimeout);
      if (response.statusCode < 200 || response.statusCode >= 300) {
        if (shouldRetryFlagsUpload(response.statusCode)) {
          _backoff.failed();
          _restore(exposures, reschedule: rescheduleOnFailure);
          return false;
        }
        _backoff.reset();
        return true;
      }
      _backoff.reset();
      return true;
    } catch (_) {
      _backoff.failed();
      _restore(exposures, reschedule: rescheduleOnFailure);
      return false;
    }
  }

  Map<String, Object?> _buildExposureEvent({
    required String flagKey,
    required FlagAssignment assignment,
    required FlagsEvaluationContext evaluationContext,
  }) {
    final subject = {
      'id': evaluationContext.targetingKey,
      'attributes': sanitizeJsonValue(evaluationContext.attributes),
    };
    final serialId = assignment.serialId;
    final features = assignment.features.forDestination(
      SplitFeatureDestination.exposure,
    );
    return {
      'timestamp': runtime.configuration.dateProvider().millisecondsSinceEpoch,
      'allocation': {'key': assignment.allocationKey},
      'flag': {'key': flagKey},
      'variant': {'key': assignment.variationKey},
      'serial_id': ?serialId,
      'subject': subject,
      if (features.isNotEmpty) 'features': features,
    };
  }

  Map<String, Object?> _buildDetailsExposureEvent(
    DatadogFlagEvaluationDetails<Object?> details,
    FlagsEvaluationContext evaluationContext,
  ) {
    final subject = {
      'id': evaluationContext.targetingKey,
      'attributes': sanitizeJsonValue(evaluationContext.attributes),
    };
    final features = details.features?.exposureEvent ?? const {};
    return {
      'timestamp': details.evaluatedAtMs,
      'allocation': {'key': details.allocationKey},
      'flag': {'key': details.flagKey},
      'variant': {'key': details.variant},
      'serial_id': ?details.serialId,
      'subject': subject,
      if (features.isNotEmpty) 'features': features,
    };
  }

  void _restore(
    List<Map<String, Object?>> exposures, {
    required bool reschedule,
  }) {
    _pendingExposures.insertAll(0, exposures);
    if (reschedule && !_shutdownDrainActive) {
      _scheduleRetryFlush();
    }
  }

  void _scheduleFlush() {
    _scheduleFlushAfter(
      _uploadInFlight == null ? _exposureFlushDelay : _exposureFlushRetryDelay,
    );
  }

  void _scheduleRetryFlush() {
    _scheduleFlushAfter(
      _backoff.remaining > Duration.zero
          ? _backoff.remaining
          : _exposureFlushRetryDelay,
    );
  }

  void _scheduleFlushAfter(Duration delay) {
    if (_shutdownDrainActive || _flushTimer != null) {
      return;
    }

    _flushTimer = Timer(delay, () {
      _flushTimer = null;
      unawaited(_flushPendingExposures(rescheduleOnFailure: true));
    });
  }

  Uri _exposureEndpoint() {
    final datadogConfig = runtime.datadogConfig;
    return runtime.configuration.customExposureEndpoint ??
        datadogConfig.intakeEndpoint().replace(path: '/api/v2/exposures');
  }
}

@immutable
final class _ExposureCacheKey {
  final String targetingKey;
  final String flagKey;

  const _ExposureCacheKey({required this.targetingKey, required this.flagKey});

  @override
  bool operator ==(Object other) {
    return other is _ExposureCacheKey &&
        other.targetingKey == targetingKey &&
        other.flagKey == flagKey;
  }

  @override
  int get hashCode {
    return Object.hash(targetingKey, flagKey);
  }
}

@immutable
final class _ExposureCacheValue {
  final String allocationKey;
  final String variationKey;
  final int? serialId;

  const _ExposureCacheValue({
    required this.allocationKey,
    required this.variationKey,
    required this.serialId,
  });

  _ExposureCacheValue.of(FlagAssignment assignment)
    : this(
        allocationKey: assignment.allocationKey,
        variationKey: assignment.variationKey,
        serialId: assignment.serialId,
      );

  _ExposureCacheValue.ofDetails(DatadogFlagEvaluationDetails<Object?> details)
    : this(
        allocationKey: details.allocationKey!,
        variationKey: details.variant!,
        serialId: details.serialId,
      );

  @override
  bool operator ==(Object other) {
    return other is _ExposureCacheValue &&
        other.allocationKey == allocationKey &&
        other.variationKey == variationKey &&
        other.serialId == serialId;
  }

  @override
  int get hashCode {
    return Object.hash(allocationKey, variationKey, serialId);
  }
}

const _exposureFlushDelay = Duration(seconds: 10);
const _exposureFlushRetryDelay = Duration(milliseconds: 500);
