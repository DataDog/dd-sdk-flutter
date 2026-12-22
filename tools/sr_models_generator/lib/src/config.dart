// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:io';

import 'package:checked_yaml/checked_yaml.dart';
import 'package:json_annotation/json_annotation.dart';
import 'package:meta/meta.dart';
import 'package:path/path.dart' as p;

import 'resolver.dart';

part 'config.g.dart';

/// The generator configuration, read from `sr_models_generator.yaml`.
@immutable
@JsonSerializable(
  anyMap: true,
  checked: true,
  createToJson: false,
  disallowUnrecognizedKeys: true,
  fieldRename: FieldRename.snake,
)
final class GeneratorConfig {
  GeneratorConfig({
    required this.schemas,
    required this.rootSchemas,
    required this.output,
    this.localSchemas,
    this.samples,
    this.typePrefix,
    this.stripFromTitles,
    this.typeRenames,
  }) {
    schemas.checkNotBlank('schemas');
    if (rootSchemas.isEmpty) {
      throw ArgumentError.value(
        rootSchemas,
        'rootSchemas',
        'Must not be empty.',
      );
    }
    for (final schema in rootSchemas) {
      schema.checkNotBlank('rootSchemas');
    }
    output.checkNotBlank('output');
    localSchemas?.checkNotBlank('localSchemas');
    typePrefix?.checkNotBlank('typePrefix');
    for (final prefix in stripFromTitles ?? const <String>[]) {
      prefix.checkNotBlank('stripFromTitles');
    }
    for (final MapEntry(:key, :value) in (typeRenames ?? const {}).entries) {
      key.checkNotBlank('typeRenames');
      value.checkNotBlank('typeRenames');
    }
  }

  factory GeneratorConfig.fromJson(Map json) => _$GeneratorConfigFromJson(json);

  /// Reads and validates the configuration file at [path].
  factory GeneratorConfig.load(String path) {
    final file = File(path);
    if (!file.existsSync()) {
      throw ConfigException('Configuration file not found: $path');
    }
    return GeneratorConfig.parse(file.readAsStringSync(), file: path);
  }

  /// Parses [source], the contents of the configuration file at [file].
  ///
  /// [output], [localSchemas] and the samples' output are resolved against
  /// the directory of [file].
  factory GeneratorConfig.parse(String source, {required String file}) {
    final GeneratorConfig config;
    try {
      config = checkedYamlDecode(
        source,
        (map) => GeneratorConfig.fromJson(map!),
        sourceUrl: Uri.file(file),
      );
    } on ParsedYamlException catch (e) {
      throw ConfigException(e.formattedMessage ?? e.message);
    }
    String resolve(String path) => p.normalize(p.join(p.dirname(file), path));
    final localSchemas = switch (config.localSchemas) {
      final path? => resolve(path),
      null => null,
    };
    if (localSchemas != null && !Directory(localSchemas).existsSync()) {
      throw ConfigException(
        '$file: "local_schemas" is not a directory: $localSchemas',
      );
    }
    return GeneratorConfig(
      schemas: config.schemas,
      rootSchemas: config.rootSchemas,
      output: resolve(config.output),
      localSchemas: localSchemas,
      samples: switch (config.samples) {
        final samples? => Samples(
          dataset: samples.dataset,
          output: resolve(samples.output),
        ),
        null => null,
      },
      typePrefix: config.typePrefix,
      stripFromTitles: config.stripFromTitles,
      typeRenames: config.typeRenames,
    );
  }

  /// The folder under which the schemas of [localSchemas] appear to those of
  /// the [schemas] dataset.
  static const localSchemasFolder = 'flutter';

  /// The dataset of `external_data/` holding the schemas.
  @JsonKey(required: true)
  final String schemas;

  /// Entry points of the schemas, relative to the [schemas] dataset; the
  /// schemas of [localSchemas] are under [localSchemasFolder].
  @JsonKey(required: true)
  final List<String> rootSchemas;

  /// Resolved against the configuration file's directory.
  @JsonKey(required: true)
  final String output;

  /// Resolved against the configuration file's directory.
  final String? localSchemas;

  final Samples? samples;

  final String? typePrefix;

  final List<String>? stripFromTitles;

  /// Generated name or schema location -> the name to use.
  final Map<String, String>? typeRenames;

  /// The `mounts` of a `SchemaLoader` that makes [localSchemas] available.
  Map<String, String> get schemaMounts => {localSchemasFolder: ?localSchemas};

  /// How generated types are named.
  NamingOptions get naming => NamingOptions(
    typePrefix: typePrefix ?? const NamingOptions().typePrefix,
    stripFromTitles: stripFromTitles ?? const NamingOptions().stripFromTitles,
    renames: typeRenames ?? const NamingOptions().renames,
  );
}

/// The `samples` section: the rum-events-format samples written as Dart
/// constants, for the tests of the generated models.
@immutable
@JsonSerializable(
  anyMap: true,
  checked: true,
  createToJson: false,
  disallowUnrecognizedKeys: true,
)
final class Samples {
  Samples({required this.dataset, required this.output}) {
    dataset.checkNotBlank('dataset');
    output.checkNotBlank('output');
  }

  factory Samples.fromJson(Map json) => _$SamplesFromJson(json);

  /// The dataset of `external_data/` holding the samples.
  @JsonKey(required: true)
  final String dataset;

  /// Resolved against the configuration file's directory.
  @JsonKey(required: true)
  final String output;
}

extension on String {
  void checkNotBlank(String name) {
    if (trim().isEmpty) {
      throw ArgumentError.value(this, name, 'Must not be blank.');
    }
  }
}

/// The configuration file is missing or invalid.
@immutable
final class ConfigException implements Exception {
  ConfigException(this.message);

  final String message;

  @override
  String toString() => message;
}
