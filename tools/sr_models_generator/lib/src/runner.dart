// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:io';

import 'package:external_data/commands/dataset_command.dart';
import 'package:external_data/lockfile.dart';
import 'package:path/path.dart' as p;

import 'config.dart';
import 'dataset.dart';
import 'generator.dart';
import 'schema_node.dart';

/// The name of the configuration file, in the directory the generator
/// runs from.
const configFileName = 'sr_models_generator.yaml';

/// What to generate: with `check`, only tell whether the generated models
/// are up to date.
typedef GeneratorOptions = ({bool check});

/// Generates the models configured in [directory]'s `sr_models_generator.yaml`
/// as [options] say, and returns the exit code.
///
/// The schemas, and the samples if configured, are read from the local copies
/// of their `external_data` datasets in the repository at [root], which must
/// be downloaded already. The models and samples are written to the
/// configured outputs.
Future<int> runGenerator(
  GeneratorOptions options, {
  required String directory,
  required Directory root,
  StringSink? out,
  StringSink? err,
}) async {
  out ??= stdout;
  err ??= stderr;
  try {
    final config = GeneratorConfig.load(p.join(directory, configFileName));
    final schemas = await Dataset.load(root, config.schemas);
    final library = await generateLibrary(
      config,
      schemasRoot: schemas.directory,
      source: schemas.url,
    );
    final samples = switch (config.samples) {
      final samples? => await _generateSamples(samples, root),
      null => null,
    };
    final output = File(config.output);
    if (options.check) {
      final results = [
        _check(output, library.code, schemas, out: out, err: err),
        if (samples case (final generated, final file, final dataset))
          _check(file, generated.code, dataset, out: out, err: err),
      ];
      return results.every((result) => result == 0) ? 0 : 1;
    }
    output
      ..parent.createSync(recursive: true)
      ..writeAsStringSync(library.code);
    out.writeln(
      'Wrote ${library.definitions.length} types to '
      '${p.relative(config.output)}, from $schemas.',
    );
    if (samples case (final generated, final file, final dataset)) {
      file
        ..parent.createSync(recursive: true)
        ..writeAsStringSync(generated.code);
      out.writeln(
        'Wrote ${generated.count} samples to ${p.relative(file.path)}, '
        'from $dataset.',
      );
    }
    return 0;
  } on ConfigException catch (e) {
    err.writeln(e);
  } on SchemaException catch (e) {
    err.writeln('Invalid schema: $e');
  } on DatasetException catch (e) {
    err.writeln(e);
  } on LockfileException catch (e) {
    err.writeln(e);
  }
  return 1;
}

/// The [samples] library, the file to write it to, and the dataset it is
/// generated from, in the repository at [root].
Future<(GeneratedSamples, File, Dataset)> _generateSamples(
  Samples samples,
  Directory root,
) async {
  final dataset = await Dataset.load(root, samples.dataset);
  final generated = await generateSamples(
    dataset.directory,
    destination: samples.output,
    source: dataset.url,
  );
  return (generated, File(samples.output), dataset);
}

/// The exit code telling whether [output] is [code], as generated from
/// [dataset]: 0 when it is, 1 otherwise.
int _check(
  File output,
  String code,
  Dataset dataset, {
  required StringSink out,
  required StringSink err,
}) {
  const regenerate = 'Run `melos run generate:sr_models` to generate it.';
  final path = p.relative(output.path);
  if (!output.existsSync()) {
    err.writeln('$path does not exist. $regenerate');
    return 1;
  }
  final expected = code.split('\n');
  final actual = output.readAsStringSync().split('\n');
  for (var line = 0; line < expected.length || line < actual.length; line++) {
    if (line >= expected.length ||
        line >= actual.length ||
        expected[line] != actual[line]) {
      err.writeln(
        '$path is not up to date with $dataset: it differs from line '
        '${line + 1}. $regenerate',
      );
      return 1;
    }
  }
  out.writeln('$path is up to date with $dataset.');
  return 0;
}
