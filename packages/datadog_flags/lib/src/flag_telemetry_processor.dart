// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'evaluation_aggregator.dart';
import 'evaluation_context.dart';
import 'evaluation_details.dart';
import 'exposure_logger.dart';
import 'flags_log.dart';

final class ExposureDecision {
  final bool isExposure;
  final bool isCacheHit;

  const ExposureDecision({required this.isExposure, required this.isCacheHit});

  static const none = ExposureDecision(isExposure: false, isCacheHit: false);
}

/// Processes evaluation telemetry after the effective evaluation is known.
final class FlagTelemetryProcessor {
  final EvaluationAggregator _evaluationAggregator;
  final ExposureLogger _exposureLogger;
  final FlagsLogger _logger;

  FlagTelemetryProcessor(
    this._evaluationAggregator,
    this._exposureLogger, {
    FlagsLogger logger = const FlagsLogger(),
  }) : _logger = logger;

  ExposureDecision process(
    DatadogFlagEvaluationDetails<Object?> details,
    FlagsEvaluationContext? context,
  ) {
    try {
      _evaluationAggregator.recordDetails(
        details: details,
        evaluationContext: context,
      );
    } catch (error) {
      _warn('Flag evaluation telemetry failed.', error);
    }

    if (context == null ||
        details.telemetryPolicy.exposures != TelemetryDetailLevel.full ||
        !details.doLog ||
        !details.isPresentInAssignment ||
        details.allocationKey == null ||
        details.allocationKey!.isEmpty ||
        details.variant == null ||
        details.variant!.isEmpty ||
        details.exposureCacheHit == null) {
      return ExposureDecision.none;
    }
    final decision = ExposureDecision(
      isExposure: true,
      isCacheHit: details.exposureCacheHit!,
    );
    if (!decision.isCacheHit) {
      try {
        _exposureLogger.admitExposure(
          details: details,
          evaluationContext: context,
        );
      } catch (error) {
        _warn('Flag exposure telemetry failed.', error);
      }
    }
    return decision;
  }

  void _warn(String message, Object error) {
    try {
      _logger.warning(message, error: error);
    } catch (_) {}
  }
}
