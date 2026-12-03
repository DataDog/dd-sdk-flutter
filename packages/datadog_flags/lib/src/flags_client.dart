// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'dart:async';

import 'package:meta/meta.dart';

import 'evaluation_context.dart';
import 'flags_error.dart';

const datadogAllocationKeyMetadata = 'allocationKey';
const datadogDoLogMetadata = 'doLog';
const datadogVariationTypeMetadata = 'variationType';
const datadogInternalAllocationKeyMetadata = '__dd_allocation_key';
const datadogInternalDoLogMetadata = '__dd_do_log';
const datadogSerialIdMetadata = '__dd_split_serial_id';

/// Current assignment availability for a Datadog feature flags client.
@internal
enum DatadogFlagsClientStatus {
  /// No assignments are available for evaluation.
  notReady,

  /// Fresh assignments are available for evaluation.
  ready,

  /// Assignments are available, but fresh assignments are not.
  stale,

  /// No assignments are available because initialization failed.
  error,
}

/// Evaluates feature flags for one current evaluation context.
///
/// Create separate clients for separate mobile subjects, such as logged-out and
/// logged-in users. Clients are local to the Dart isolate where they are
/// created and must be recreated in background isolates.
@Deprecated(
  'Use OpenFeatureClient. Removal is planned for the next major version.',
)
abstract interface class DatadogFlagsClient {
  /// Stable name assigned by [DatadogFlags.sharedClient].
  String get name;

  /// Fetches assignments for [context] and makes them available to evaluations.
  ///
  /// The first call completes when initialization finishes or the configured
  /// initialization timeout expires. A timeout completes this future with
  /// [FlagsInitializationTimeoutException]. It does not cancel the assignment
  /// operation. A late successful response still makes assignments available.
  /// Synchronous work can block the Dart isolate, so the timeout can complete
  /// later than its configured wall-clock budget.
  /// If a later call supersedes the first call, the first call remains bounded
  /// by its original deadline. The later call does not use this timeout.
  ///
  /// Evaluations return their provided default value with a `providerNotReady`
  /// error until assignments are available and while assignments are withheld.
  /// A targeting-key change immediately withholds the installed assignments.
  /// By default, same-key attribute changes retain assignments while pending or failed.
  /// Setting [strictContextSwitchingAttribute] to `true` in context attributes
  /// also requires matching targeting attributes and withholds assignments
  /// after failure.
  /// Strict retries require a successful fetch before evaluations recover.
  /// Throws [StateError] if this client has been shut down.
  ///
  /// When evaluation telemetry opt-out is enabled, only boolean
  /// `dd_evaluation_telemetry_opt_out=true` suppresses new evaluation telemetry.
  /// Opting out and opting the same subject back in apply immediately,
  /// including during a pending or failed refresh. Each named client has
  /// separate policy.
  /// Switching subjects keeps opted-out assignments suppressed while the next
  /// subject loads. The attribute remains available for targeting and exposures.
  Future<void> initialize(FlagsEvaluationContext context);

  /// Evaluates a boolean flag and returns details about the result.
  FlagDetails<bool> getBooleanDetails({
    required String key,
    required bool defaultValue,
  });

  /// Evaluates a string flag and returns details about the result.
  FlagDetails<String> getStringDetails({
    required String key,
    required String defaultValue,
  });

  /// Evaluates an integer flag and returns details about the result.
  FlagDetails<int> getIntegerDetails({
    required String key,
    required int defaultValue,
  });

  /// Evaluates a floating-point flag and returns details about the result.
  FlagDetails<double> getDoubleDetails({
    required String key,
    required double defaultValue,
  });

  /// Evaluates a JSON-compatible flag and returns details about the result.
  FlagDetails<Object?> getObjectDetails({
    required String key,
    required Object? defaultValue,
  });

  /// Clears this client's assignments from memory and persistent storage.
  Future<void> reset();

  /// Stops background work and sends any pending telemetry for this client.
  Future<void> shutdown();
}

/// Optional assignment lifecycle state exposed by Datadog SDK clients.
///
/// This is separate from [DatadogFlagsClient] so existing custom clients and
/// test doubles are not required to implement lifecycle reporting.
@internal
abstract interface class DatadogFlagsClientLifecycle {
  /// Current assignment availability for this client.
  DatadogFlagsClientStatus get status;

  /// Emits changes to assignment availability for this client.
  ///
  /// Read [status] before subscribing when the current value is required.
  Stream<DatadogFlagsClientStatus> get statusChanges;

  /// Context associated with the assignments currently used for evaluation.
  ///
  /// Returns null before assignments load and while they are withheld.
  /// The strict context-switching attribute is not included.
  FlagsEvaluationContext? get evaluationContext;
}

/// Result of a typed flag evaluation.
@Deprecated(
  'Use FlagEvaluationDetails. Removal is planned for the next major version.',
)
class FlagDetails<T> {
  /// Flag key that was evaluated.
  final String key;

  /// Evaluated value, or the caller-provided default when evaluation fails.
  final T value;

  /// Variant name returned by the assignments service, when available.
  final String? variant;

  /// Provider-specific evaluation reason, when available.
  ///
  /// Returns `CACHED` for a successful evaluation from an
  /// installed store snapshot until a network response replaces it.
  final String? reason;

  /// Programmatic error describing why the default value was returned.
  final FlagEvaluationError? error;

  /// Whether automatic evaluation reporting must be suppressed for this result.
  ///
  /// Captures the reporting decision for this evaluation, including errors.
  /// Automatic telemetry integrations skip reporting when this is true.
  /// Activated by [DatadogFlagsConfiguration.enableEvaluationTelemetryOptOutParameter].
  /// This does not suppress experiment exposures.
  final bool evaluationTelemetryOptedOut;

  /// Provider-specific metadata associated with a successful evaluation.
  final Map<String, Object> flagMetadata;

  /// Creates immutable details for a flag evaluation result.
  const FlagDetails({
    required this.key,
    required this.value,
    this.variant,
    this.reason,
    this.error,
    this.evaluationTelemetryOptedOut = false,
    this.flagMetadata = const {},
  });
}
