// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'package:meta/meta.dart';

import 'assignment.dart';

/// One dependency reached while evaluating a precomputed root assignment.
///
/// These values come from the schema-validated UFC response. Decoding uses
/// Dart's native casts instead of duplicating the UFC schema in the SDK.
@immutable
sealed class DependencyEvaluation {
  final String flagKey;

  const DependencyEvaluation(this.flagKey);

  factory DependencyEvaluation.fromJson(Map<String, Object?> json) {
    final flagKey = json['flagKey'] as String;
    if (json['reason'] == 'ERROR') {
      return FailedDependencyEvaluation(
        flagKey: flagKey,
        errorCode: json['errorCode'] as String,
        errorMessage: json['errorMessage'] as String?,
      );
    }
    return SuccessfulDependencyEvaluation(
      flagKey: flagKey,
      isPresentInAssignment: json['isPresentInAssignment'] as bool,
    );
  }

  Map<String, Object?> toJson();

  static List<DependencyEvaluation> listFromJson(Object? value) {
    if (value == null) return const [];
    return List.unmodifiable([
      for (final item in value as List)
        DependencyEvaluation.fromJson(Map<String, Object?>.from(item as Map)),
    ]);
  }
}

@immutable
final class SuccessfulDependencyEvaluation extends DependencyEvaluation {
  final bool isPresentInAssignment;

  const SuccessfulDependencyEvaluation({
    required String flagKey,
    required this.isPresentInAssignment,
  }) : super(flagKey);

  @override
  Map<String, Object?> toJson() => {
    'flagKey': flagKey,
    'isPresentInAssignment': isPresentInAssignment,
  };
}

@immutable
final class FailedDependencyEvaluation extends DependencyEvaluation {
  final String errorCode;
  final String? errorMessage;

  const FailedDependencyEvaluation({
    required String flagKey,
    required this.errorCode,
    this.errorMessage,
  }) : super(flagKey);

  @override
  Map<String, Object?> toJson() => {
    'flagKey': flagKey,
    'reason': 'ERROR',
    'errorCode': errorCode,
    if (errorMessage != null) 'errorMessage': errorMessage,
  };
}

@immutable
final class FlagEvaluationFailure {
  final String reason;
  final String errorCode;
  final String? errorMessage;
  final List<DependencyEvaluation> dependencyEvaluations;

  const FlagEvaluationFailure({
    required this.reason,
    required this.errorCode,
    this.errorMessage,
    this.dependencyEvaluations = const [],
  });

  factory FlagEvaluationFailure.fromJson(Map<String, Object?> json) =>
      FlagEvaluationFailure(
        reason: json['reason'] as String,
        errorCode: json['errorCode'] as String,
        errorMessage: json['errorMessage'] as String?,
        dependencyEvaluations: DependencyEvaluation.listFromJson(
          json['dependencyEvaluations'],
        ),
      );

  Map<String, Object?> toJson() => {
    'reason': reason,
    'errorCode': errorCode,
    if (errorMessage != null) 'errorMessage': errorMessage,
    if (dependencyEvaluations.isNotEmpty)
      'dependencyEvaluations': [
        for (final dependency in dependencyEvaluations) dependency.toJson(),
      ],
  };
}

@immutable
final class ResolvedDependencyEvaluation {
  final String flagKey;
  final FlagAssignment? assignment;
  final String reason;
  final String? errorCode;
  final String? errorMessage;
  final bool isPresentInAssignment;

  ResolvedDependencyEvaluation.success({
    required this.flagKey,
    required FlagAssignment this.assignment,
    required this.isPresentInAssignment,
  }) : reason = assignment.reason,
       errorCode = null,
       errorMessage = null;

  const ResolvedDependencyEvaluation.error({
    required this.flagKey,
    required this.errorCode,
    this.errorMessage,
  }) : assignment = null,
       reason = 'ERROR',
       isPresentInAssignment = false;
}

@immutable
final class FlagResolutionData {
  final FlagAssignment? assignment;
  final FlagEvaluationFailure? failure;
  final List<ResolvedDependencyEvaluation> dependencies;

  const FlagResolutionData({
    this.assignment,
    this.failure,
    this.dependencies = const [],
  });
}
