// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'package:json_annotation/json_annotation.dart';
import 'package:meta/meta.dart';

import 'assignment.dart';
import 'dependency_evaluation.dart';
import 'flag_key_obfuscation.dart';

part 'precompute_response.g.dart';

@immutable
@JsonSerializable(createToJson: false)
final class PrecomputeResponse {
  final PrecomputeData data;

  const PrecomputeResponse({required this.data});

  factory PrecomputeResponse.fromJson(Map<String, Object?> json) =>
      _$PrecomputeResponseFromJson(json);
}

@immutable
@JsonSerializable(createToJson: false)
final class PrecomputeData {
  final PrecomputeAttributes attributes;

  const PrecomputeData({required this.attributes});

  factory PrecomputeData.fromJson(Map<String, Object?> json) =>
      _$PrecomputeDataFromJson(json);
}

@immutable
@JsonSerializable(createToJson: false)
final class PrecomputeAttributes {
  final DateTime? createdAt;
  @JsonKey(fromJson: _environmentFromJson)
  final String? environment;
  @JsonKey(fromJson: _flagsFromJson)
  final Map<String, FlagAssignment> flags;
  @JsonKey(fromJson: _flagEvaluationErrorsFromJson)
  final Map<String, FlagEvaluationFailure> flagEvaluationErrors;
  @JsonKey(includeFromJson: false)
  final FlagKeyObfuscation? obfuscation;
  @JsonKey(defaultValue: false)
  final bool observeFullEvaluationData;

  const PrecomputeAttributes({
    this.createdAt,
    this.environment,
    required this.flags,
    this.flagEvaluationErrors = const {},
    this.obfuscation,
    this.observeFullEvaluationData = false,
  });

  factory PrecomputeAttributes.fromJson(Map<String, Object?> json) {
    final obfuscation = FlagKeyObfuscation.fromSnapshot(json);
    final flags = json['flags'] as Map<String, dynamic>;
    final errors = json['flagEvaluationErrors'] as Map<String, dynamic>?;
    obfuscation?.validateKeys({...flags.keys, ...?errors?.keys});
    final decoded = _$PrecomputeAttributesFromJson(json);
    return PrecomputeAttributes(
      flags: decoded.flags,
      flagEvaluationErrors: decoded.flagEvaluationErrors,
      createdAt: decoded.createdAt,
      environment: decoded.environment,
      obfuscation: obfuscation,
      observeFullEvaluationData: decoded.observeFullEvaluationData,
    );
  }
}

Map<String, FlagEvaluationFailure> _flagEvaluationErrorsFromJson(
  Map<String, dynamic>? json,
) => json == null
    ? const {}
    : Map.unmodifiable(
        json.map(
          (key, value) => MapEntry(
            key,
            FlagEvaluationFailure.fromJson(
              Map<String, Object?>.from(value as Map),
            ),
          ),
        ),
      );

Map<String, FlagAssignment> _flagsFromJson(Map<String, dynamic> json) {
  final assignments = <String, FlagAssignment>{};
  for (final entry in json.entries) {
    try {
      assignments[entry.key] = FlagAssignment.fromJson(
        Map<String, Object?>.from(entry.value as Map),
      );
    } catch (_) {
      continue;
    }
  }
  return assignments;
}

String? _environmentFromJson(Object? value) {
  if (value is String) {
    return value;
  }
  if (value is Map) {
    final name = value['name'];
    if (name is String) {
      return name;
    }
  }
  return null;
}
