// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:io';

import 'package:path/path.dart' as p;
import 'package:sr_models_generator/sr_models_generator.dart';
import 'package:test/test.dart';

import 'support/package_root.dart';

void main() {
  const valid = '''
schemas: test_schemas
root_schemas:
  - root-schema.json
output: ../out/models.dart
''';
  final file = p.join('config', 'sr_models_generator.yaml');

  Matcher throwsConfigException(String message) => throwsA(
    isA<ConfigException>().having(
      (e) => e.message,
      'message',
      contains(message),
    ),
  );

  /// [valid] without the line that sets [key].
  String without(String key) => valid
      .split('\n')
      .where((line) => !line.trimLeft().startsWith('$key:'))
      .join('\n');

  group('parse', () {
    test('reads every setting', () {
      final config = GeneratorConfig.parse(valid, file: file);
      expect(config.schemas, 'test_schemas');
      expect(config.rootSchemas, ['root-schema.json']);
      expect(config.localSchemas, isNull);
      expect(config.schemaMounts, isEmpty);
    });

    test('uses the default naming when the file does not set it', () {
      final naming = GeneratorConfig.parse(valid, file: file).naming;
      expect(naming.typePrefix, 'SR');
      expect(naming.stripFromTitles, ['Mobile']);
      expect(naming.renames, isEmpty);
    });

    test('reads the naming settings', () {
      final naming = GeneratorConfig.parse('''
$valid
type_prefix: DD
strip_from_titles: [Mobile, Common]
type_renames:
  SRWireframeClip: SRContentClip
  "a.json#/properties/b": SRB
''', file: file).naming;
      expect(naming.typePrefix, 'DD');
      expect(naming.stripFromTitles, ['Mobile', 'Common']);
      expect(naming.renames, {
        'SRWireframeClip': 'SRContentClip',
        'a.json#/properties/b': 'SRB',
      });
    });

    test('resolves the output relative to the configuration file', () {
      final config = GeneratorConfig.parse(valid, file: file);
      expect(config.output, p.join('out', 'models.dart'));
    });

    test('reads the samples, resolving their output against the file', () {
      final config = GeneratorConfig.parse(
        '${valid}samples:\n  dataset: test_samples\n  output: gen.dart\n',
        file: file,
      );
      expect(config.samples?.dataset, 'test_samples');
      expect(config.samples?.output, p.join('config', 'gen.dart'));
    });

    test('has no samples when the file does not set them', () {
      expect(GeneratorConfig.parse(valid, file: file).samples, isNull);
    });

    // Description -> (configuration, the error it gives).
    final invalid = {
      'invalid YAML': ('a: [', 'Expected node content'),
      'a document that is not a map': ('- a', 'Not a map'),
      'an unknown setting': ('${valid}type_prefx: DD\n', 'Unrecognized keys'),
      'missing schemas': (
        without('schemas'),
        'Required keys are missing: schemas.',
      ),
      'blank schemas': (
        valid.replaceFirst('schemas: test_schemas', 'schemas: " "'),
        '"schemas". Must not be blank.',
      ),
      'missing root_schemas': (
        without('root_schemas').replaceFirst('  - root-schema.json\n', ''),
        'Required keys are missing: root_schemas.',
      ),
      'empty root_schemas': (
        valid.replaceFirst(
          'root_schemas:\n  - root-schema.json',
          'root_schemas: []',
        ),
        '"root_schemas". Must not be empty.',
      ),
      'a root_schemas that is not a list': (
        valid.replaceFirst(
          'root_schemas:\n  - root-schema.json',
          'root_schemas: root-schema.json',
        ),
        'Unsupported value for "root_schemas"',
      ),
      'a missing output': (
        without('output'),
        'Required keys are missing: output.',
      ),
      'a blank output': (
        valid.replaceFirst('output: ../out/models.dart', 'output: " "'),
        '"output". Must not be blank.',
      ),
      'a blank local_schemas': (
        '${valid}local_schemas: " "\n',
        '"local_schemas". Must not be blank.',
      ),
      'a local_schemas that does not exist': (
        '${valid}local_schemas: missing\n',
        '"local_schemas" is not a directory',
      ),
      'a blank type_prefix': (
        '${valid}type_prefix: ""\n',
        '"type_prefix". Must not be blank.',
      ),
      'a type_prefix that is not a string': (
        '${valid}type_prefix: [SR]\n',
        'Unsupported value for "type_prefix"',
      ),
      'a blank strip_from_titles prefix': (
        '${valid}strip_from_titles: [Mobile, ""]\n',
        '"strip_from_titles". Must not be blank.',
      ),
      'a blank type_renames name': (
        '${valid}type_renames: {SRA: ""}\n',
        '"type_renames". Must not be blank.',
      ),
      'samples without an output': (
        '${valid}samples:\n  dataset: a\n',
        'Required keys are missing: output.',
      ),
      'an unknown samples setting': (
        '${valid}samples:\n  dataset: a\n  output: b\n  files: c\n',
        'Unrecognized keys: [files]',
      ),
      'a blank samples dataset': (
        '${valid}samples:\n  dataset: " "\n  output: b\n',
        '"dataset". Must not be blank.',
      ),
      'type_renames that is not a map': (
        '${valid}type_renames: [SRA]\n',
        'Unsupported value for "type_renames"',
      ),
    };
    for (final MapEntry(key: description, value: (source, message))
        in invalid.entries) {
      test('fails on $description', () {
        expect(
          () => GeneratorConfig.parse(source, file: file),
          throwsConfigException(message),
        );
      });
    }
  });

  group('load', () {
    late Directory dir;
    setUp(() => dir = Directory.systemTemp.createTempSync('sr_config_test'));
    tearDown(() => dir.deleteSync(recursive: true));

    test('mounts local_schemas, relative to the file, as "flutter"', () {
      Directory(p.join(dir.path, 'schemas')).createSync();
      final path = p.join(dir.path, 'sr_models_generator.yaml');
      File(path).writeAsStringSync('$valid\nlocal_schemas: schemas\n');

      final config = GeneratorConfig.load(path);

      expect(config.localSchemas, p.join(dir.path, 'schemas'));
      expect(config.schemaMounts, {'flutter': p.join(dir.path, 'schemas')});
    });

    test('fails when the file does not exist', () {
      expect(
        () => GeneratorConfig.load(p.join(dir.path, 'missing.yaml')),
        throwsConfigException('not found'),
      );
    });
  });

  test('the repository configuration is valid', () async {
    final root = await packageRoot();
    final config = GeneratorConfig.load(
      p.join(root, 'sr_models_generator.yaml'),
    );
    expect(config.naming.typePrefix, 'SR');
    expect(config.naming.stripFromTitles, ['Mobile']);
    expect(config.naming.renames, {
      'SRWireframeClip': 'SRContentClip',
      'SRTextPositionAlignment': 'SRAlignment',
      'SRAlignmentHorizontal': 'SRHorizontalAlignment',
      'SRAlignmentVertical': 'SRVerticalAlignment',
      'SRTextPositionPadding': 'SRPadding',
      'SRPointerInteractionDataPointerEventType': 'SRPointerEventType',
      'SRPointerInteractionDataPointerType': 'SRPointerType',
      'SRIncrementalData': 'SRIncrementalSnapshotData',
      'SRMutationData': 'SRIncrementalMutationData',
      'SRIncrementalMutationDataAdds': 'SRIncrementalAdd',
      'SRIncrementalMutationDataRemoves': 'SRIncrementalRemove',
      'SRWireframeUpdateMutation': 'SRIncrementalUpdate',
    });
    expect(config.schemas, 'session_replay_schemas');
    expect(config.rootSchemas, [
      'mobile/segment-schema.json',
      'flutter/enriched-record-schema.json',
    ]);
    expect(config.localSchemas, p.join(root, 'schemas'));
    expect(config.schemaMounts, {'flutter': p.join(root, 'schemas')});
    expect(
      config.output,
      p.normalize(
        p.join(
          root,
          '../../packages/datadog_session_replay/lib/src/generated/sr_data_models.dart',
        ),
      ),
    );
    expect(config.samples?.dataset, 'session_replay_samples');
    expect(
      config.samples?.output,
      p.normalize(
        p.join(
          root,
          '../../packages/datadog_session_replay/test/generated/sr_samples.dart',
        ),
      ),
    );
  });
}
