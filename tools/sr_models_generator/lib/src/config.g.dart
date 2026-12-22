// GENERATED CODE - DO NOT MODIFY BY HAND

part of 'config.dart';

// **************************************************************************
// JsonSerializableGenerator
// **************************************************************************

GeneratorConfig _$GeneratorConfigFromJson(Map json) => $checkedCreate(
  'GeneratorConfig',
  json,
  ($checkedConvert) {
    $checkKeys(
      json,
      allowedKeys: const [
        'schemas',
        'root_schemas',
        'output',
        'local_schemas',
        'samples',
        'type_prefix',
        'strip_from_titles',
        'type_renames',
      ],
      requiredKeys: const ['schemas', 'root_schemas', 'output'],
    );
    final val = GeneratorConfig(
      schemas: $checkedConvert('schemas', (v) => v as String),
      rootSchemas: $checkedConvert(
        'root_schemas',
        (v) => (v as List<dynamic>).map((e) => e as String).toList(),
      ),
      output: $checkedConvert('output', (v) => v as String),
      localSchemas: $checkedConvert('local_schemas', (v) => v as String?),
      samples: $checkedConvert(
        'samples',
        (v) => v == null ? null : Samples.fromJson(v as Map),
      ),
      typePrefix: $checkedConvert('type_prefix', (v) => v as String?),
      stripFromTitles: $checkedConvert(
        'strip_from_titles',
        (v) => (v as List<dynamic>?)?.map((e) => e as String).toList(),
      ),
      typeRenames: $checkedConvert(
        'type_renames',
        (v) => (v as Map?)?.map((k, e) => MapEntry(k as String, e as String)),
      ),
    );
    return val;
  },
  fieldKeyMap: const {
    'rootSchemas': 'root_schemas',
    'localSchemas': 'local_schemas',
    'typePrefix': 'type_prefix',
    'stripFromTitles': 'strip_from_titles',
    'typeRenames': 'type_renames',
  },
);

Samples _$SamplesFromJson(Map json) =>
    $checkedCreate('Samples', json, ($checkedConvert) {
      $checkKeys(
        json,
        allowedKeys: const ['dataset', 'output'],
        requiredKeys: const ['dataset', 'output'],
      );
      final val = Samples(
        dataset: $checkedConvert('dataset', (v) => v as String),
        output: $checkedConvert('output', (v) => v as String),
      );
      return val;
    });
