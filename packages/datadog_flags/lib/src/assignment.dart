// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'package:json_annotation/json_annotation.dart';
import 'package:meta/meta.dart';

import 'json_value.dart';
import 'dependency_evaluation.dart';
import 'flag_key_obfuscation.dart';
import 'split_features.dart';

part 'assignment.g.dart';

enum FlagVariationType {
  boolean('boolean'),
  string('string'),
  integer('integer'),
  float('float'),
  number('number'),
  object('object');

  final String wireName;

  const FlagVariationType(this.wireName);

  factory FlagVariationType.fromWireName(String name) {
    for (final type in values) {
      if (type.wireName == name) {
        return type;
      }
    }
    throw FormatException('Unsupported flag variation type: $name');
  }

  Object decodeVariationValue(Object value) {
    return switch (this) {
      FlagVariationType.boolean when value is bool => value,
      FlagVariationType.string when value is String => value,
      FlagVariationType.integer when value is int => value,
      FlagVariationType.float when value is num => value.toDouble(),
      FlagVariationType.number when value is num => value,
      FlagVariationType.object => sanitizeJsonValue(value)!,
      _ => throw FormatException('Invalid variation value for $wireName'),
    };
  }

  static String toWireName(FlagVariationType type) => type.wireName;
}

@immutable
final class PrecomputedAssignments {
  final Map<String, FlagAssignment> flags;
  final Map<String, FlagEvaluationFailure> flagEvaluationErrors;
  final DateTime? createdAt;
  final String? environment;
  final FlagKeyObfuscation? obfuscation;
  final bool observeFullEvaluationData;

  /// Reason from `DD-Flag-Selection-Ignored`, or null when not reported.
  final String? flagSelectionIgnoredReason;

  const PrecomputedAssignments({
    required this.flags,
    this.flagEvaluationErrors = const {},
    this.createdAt,
    this.environment,
    this.obfuscation,
    this.observeFullEvaluationData = false,
    this.flagSelectionIgnoredReason,
  });
}

@immutable
@JsonSerializable(constructor: '_', explicitToJson: true)
final class FlagAssignment {
  final String allocationKey;
  final String variationKey;
  @JsonKey(
    fromJson: FlagVariationType.fromWireName,
    toJson: FlagVariationType.toWireName,
  )
  final FlagVariationType variationType;
  @JsonKey(toJson: sanitizeJsonValue)
  final Object variationValue;
  final String reason;
  final bool doLog;
  final int? serialId;
  @JsonKey(fromJson: SplitFeature.listFromJson, includeToJson: false)
  final List<SplitFeature> features;
  @JsonKey(fromJson: DependencyEvaluation.listFromJson, includeToJson: false)
  final List<DependencyEvaluation> dependencyEvaluations;

  // Stored assignments omit `features` when there are none.
  @JsonKey(name: 'features', includeIfNull: false, includeToJson: true)
  List<SplitFeature>? get _storedFeatures => features.isEmpty ? null : features;

  @JsonKey(
    name: 'dependencyEvaluations',
    includeIfNull: false,
    includeToJson: true,
  )
  List<Map<String, Object?>>? get _storedDependencyEvaluations =>
      dependencyEvaluations.isEmpty
      ? null
      : [for (final dependency in dependencyEvaluations) dependency.toJson()];

  const FlagAssignment._({
    required this.allocationKey,
    required this.variationKey,
    required this.variationType,
    required this.variationValue,
    required this.reason,
    required this.doLog,
    this.serialId,
    this.features = const [],
    this.dependencyEvaluations = const [],
  });

  factory FlagAssignment.fromJson(Map<String, Object?> json) {
    final assignment = _$FlagAssignmentFromJson(json);
    final variationValue = assignment.variationType.decodeVariationValue(
      assignment.variationValue,
    );

    return FlagAssignment._(
      allocationKey: assignment.allocationKey,
      variationKey: assignment.variationKey,
      variationType: assignment.variationType,
      variationValue: variationValue,
      reason: assignment.reason,
      doLog: assignment.doLog,
      serialId: assignment.serialId,
      features: assignment.features,
      dependencyEvaluations: assignment.dependencyEvaluations,
    );
  }

  Map<String, Object?> toJson() => _$FlagAssignmentToJson(this);
}
