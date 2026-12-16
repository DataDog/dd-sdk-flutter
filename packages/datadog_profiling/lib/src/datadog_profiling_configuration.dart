// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'package:flutter/foundation.dart';
import 'package:json_annotation/json_annotation.dart';

part 'datadog_profiling_configuration.g.dart';

/// Clamps [rate] to 0-100. Returns `null` for `null` and `NaN`.
double? _clampSampleRate(double? rate) {
  if (rate == null || rate.isNaN) return null;
  return rate.clamp(0.0, 100.0);
}

/// Configuration for Datadog continuous profiling.
///
/// Fields left `null` use the native SDK default. Sample rates are percentages
/// and are clamped to 0-100.
///
/// Profiling requires RUM to be enabled. On Android it only runs on API 35
/// (Android 15) or later; on older versions enabling it does nothing. On iOS it
/// requires iOS 15 or later. Other platforms ignore the configuration.
@immutable
@JsonSerializable(includeIfNull: false, createFactory: false)
final class DatadogProfilingConfiguration {
  /// Percentage of application launches to profile.
  ///
  /// Application launch profiling is armed for the *next* process launch, not
  /// the current one. Defaults to 5 on iOS and 15 on Android. Remote
  /// configuration can override this value.
  @JsonKey(toJson: _clampSampleRate)
  final double? applicationLaunchSampleRate;

  /// Percentage of sessions that run continuous profiling.
  ///
  /// Defaults to 5 on iOS and 15 on Android. Remote configuration can override
  /// this value.
  @JsonKey(toJson: _clampSampleRate)
  final double? continuousSampleRate;

  /// Custom endpoint to send profiles to.
  ///
  /// Must be a full absolute URL, for example `https://example.com/api/v2/profile`.
  /// On iOS an invalid value is ignored with a warning.
  ///
  /// Defaults to the endpoint of the configured Datadog site.
  final String? customEndpoint;

  /// Whether an ANR (Application Not Responding) starts a profile.
  ///
  /// Android only; ignored on iOS. Defaults to `true`.
  final bool? enableAnrTrigger;

  const DatadogProfilingConfiguration({
    this.applicationLaunchSampleRate,
    this.continuousSampleRate,
    this.customEndpoint,
    this.enableAnrTrigger,
  });

  /// Encodes the configuration for the native bridge, omitting `null` fields.
  Map<String, Object?> toJson() => _$DatadogProfilingConfigurationToJson(this);
}
