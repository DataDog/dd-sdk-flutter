// Unless explicitly stated otherwise all files in this repository are licensed
// under the Apache License Version 2.0. This product includes software
// developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-Present Datadog, Inc.

import 'dart:convert';

import 'package:crypto/crypto.dart';
import 'package:meta/meta.dart';

import 'assignment.dart';
import 'datadog_flags_config.dart';
import 'dependency_evaluation.dart';
import 'evaluation_context.dart';
import 'flag_key_obfuscation.dart';
import 'flag_selection.dart';

/// Storage contract for last-known feature flag assignments.
abstract class DatadogFlagsStore {
  /// Creates a storage adapter for flag assignment snapshots.
  const DatadogFlagsStore();

  /// Reads stored assignment data for [clientName].
  Future<FlagsData?> read(String clientName);

  /// Writes assignment [data] for [clientName].
  ///
  /// The SDK passes a deeply detached snapshot that does not alias installed
  /// assignment state. Implementations may retain or serialize [data];
  /// mutating it cannot alter current SDK evaluations.
  Future<void> write(String clientName, FlagsData data);

  /// Deletes stored assignment data for [clientName].
  Future<void> delete(String clientName);
}

/// Snapshot of flag assignments for a specific evaluation context.
@immutable
class FlagsData {
  /// Assignments keyed by the wire key for this snapshot's encoding.
  final Map<String, FlagAssignment> flags;

  /// Evaluation failures keyed by the wire key for this snapshot's encoding.
  final Map<String, FlagEvaluationFailure> flagEvaluationErrors;

  /// Evaluation context that produced [flags].
  final FlagsEvaluationContext context;

  /// Timestamp when this data was created or stored.
  final DateTime date;

  /// Encoding metadata stored with these assignments. Null means legacy keys.
  @internal
  final FlagKeyObfuscation? obfuscation;

  /// Digest identifying the site, environment, and client token.
  /// Snapshots without a scope are not eligible for restoration.
  final String? scope;

  /// Canonical selection [flags] were fetched with. Null means every flag.
  final FlagSelection? flagSelection;

  /// Whether full evaluation identity and context may be sent.
  final bool observeFullEvaluationData;

  /// Creates a flag assignment snapshot.
  const FlagsData({
    required this.flags,
    this.flagEvaluationErrors = const {},
    required this.context,
    required this.date,
    this.obfuscation,
    this.scope,
    this.flagSelection,
    this.observeFullEvaluationData = false,
  });

  /// Creates a flag assignment snapshot from persisted JSON.
  factory FlagsData.fromJson(Map<String, Object?> json) {
    final obfuscation = FlagKeyObfuscation.fromSnapshot(json);
    final flagSelection = json.containsKey('flagSelection')
        ? flagSelectionFromJson(json['flagSelection'])
        : null;
    final flags = flagSelection != null
        ? json['selectedFlags'] as Map<String, Object?>
        : obfuscation == null
        ? json['flags'] as Map<String, Object?>? ?? const {}
        : json['encodedFlags'] as Map<String, Object?>;
    final errors = obfuscation == null
        ? json['flagEvaluationErrors'] as Map<String, Object?>? ?? const {}
        : json['encodedFlagEvaluationErrors'] as Map<String, Object?>? ??
              const {};
    obfuscation?.validateKeys({...flags.keys, ...errors.keys});
    return FlagsData(
      flags: flags.map((key, value) {
        return MapEntry(
          key,
          FlagAssignment.fromJson(Map<String, Object?>.from(value as Map)),
        );
      }),
      flagEvaluationErrors: errors.map(
        (key, value) => MapEntry(
          key,
          FlagEvaluationFailure.fromJson(
            Map<String, Object?>.from(value as Map),
          ),
        ),
      ),
      context: FlagsEvaluationContext.fromJson(
        Map<String, Object?>.from(json['context'] as Map),
      ),
      date: DateTime.parse(json['date'] as String),
      obfuscation: obfuscation,
      scope: json['scope'] as String?,
      flagSelection: flagSelection,
      observeFullEvaluationData: json['observeFullEvaluationData'] == true,
    );
  }

  /// Converts this snapshot to persisted JSON.
  Map<String, Object?> toJson() {
    return {
      // Older SDKs read only `flags`. Keep encoded assignments separate so a
      // downgraded SDK cannot interpret their digests as plaintext flag keys.
      // A selected snapshot writes `flags` as a list, which older SDKs reject
      // instead of reading it as every flag or as no flags.
      if (flagSelection != null) ...{
        'flags': const <Object?>[],
        'selectedFlags': flags.map(
          (key, value) => MapEntry(key, value.toJson()),
        ),
        'flagSelection': flagSelectionToJson(flagSelection!),
      } else if (obfuscation == null)
        'flags': flags.map((key, value) => MapEntry(key, value.toJson()))
      else
        'encodedFlags': flags.map(
          (key, value) => MapEntry(key, value.toJson()),
        ),
      if (flagEvaluationErrors.isNotEmpty)
        if (obfuscation == null)
          'flagEvaluationErrors': flagEvaluationErrors.map(
            (key, value) => MapEntry(key, value.toJson()),
          )
        else
          'encodedFlagEvaluationErrors': flagEvaluationErrors.map(
            (key, value) => MapEntry(key, value.toJson()),
          ),
      'context': context.toJson(),
      'date': date.toIso8601String(),
      if (scope != null) 'scope': scope,
      if (observeFullEvaluationData) 'observeFullEvaluationData': true,
      if (obfuscation != null) ...{
        'obfuscated': true,
        'obfuscation': obfuscation!.toJson(),
      },
    };
  }
}

class InMemoryDatadogFlagsStore implements DatadogFlagsStore {
  final Map<String, FlagsData> _values = {};

  @override
  Future<FlagsData?> read(String clientName) async {
    final value = _values[clientName];
    return value == null ? null : _cloneFlagsData(value);
  }

  @override
  Future<void> write(String clientName, FlagsData data) async {
    _values[clientName] = _cloneFlagsData(data);
  }

  @override
  Future<void> delete(String clientName) async {
    _values.remove(clientName);
  }
}

FlagsData _cloneFlagsData(FlagsData value) {
  return FlagsData.fromJson(value.toJson());
}

/// Identifies the assignment configuration without storing the client token.
@internal
String flagsDataScope(DatadogFlagsConfig configuration) => sha256
    .convert(
      utf8.encode(
        jsonEncode([
          configuration.site.name,
          configuration.env,
          configuration.clientToken,
        ]),
      ),
    )
    .toString();
