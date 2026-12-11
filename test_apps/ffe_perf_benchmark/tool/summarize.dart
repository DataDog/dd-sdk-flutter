// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

// Converts the raw files of run_bench.dart into perf-result files
// (ffe-system-test-data performance-suites/perf-result.schema.json).
//
// It writes one file for each measurement. A workflow gets no evaluation file
// when one of its correctness checks fails.

import 'dart:convert';
import 'dart:io';

import 'package:args/args.dart';

const _sdkVersion = '1.2.0';
// Commit of the datadog_flags/v1.2.0 tag.
const _sdkCommit = 'aaebf4279636ded66c04398130de6db1ad1b4efe';

void main(List<String> arguments) {
  final args =
      (ArgParser()
            ..addOption('raw', mandatory: true)
            ..addOption('inputs', mandatory: true)
            ..addOption('out', mandatory: true)
            ..addOption('flutter-version', mandatory: true))
          .parse(arguments);
  final inputs =
      jsonDecode(File(args.option('inputs')!).readAsStringSync())
          as Map<String, Object?>;
  final out = Directory(args.option('out')!)..createSync(recursive: true);
  final flutterVersion = args.option('flutter-version')!;

  final rawFiles =
      Directory(args.option('raw')!)
          .listSync(recursive: true)
          .whereType<File>()
          .where((file) => file.path.endsWith('.json'))
          .toList()
        ..sort((a, b) => a.path.compareTo(b.path));
  for (final file in rawFiles) {
    final raw = jsonDecode(file.readAsStringSync()) as Map<String, Object?>;
    final meta = raw['meta'] as Map<String, Object?>;
    final runs = (raw['runs'] as List).cast<Map<String, Object?>>();
    final profile =
        (inputs['profiles'] as Map)[meta['profile']] as Map<String, Object?>;
    final series = Series(meta, flutterVersion);
    final results = switch (meta['mode']) {
      'cold' => [series.timeToReady('time_to_ready_cold', runs)],
      'warm' => [series.timeToReady('time_to_ready_warm', runs)],
      _ => series.lookups(runs, profile),
    };
    for (final (name, result) in results.nonNulls) {
      final path = '${out.path}/$name.json';
      File(path).writeAsStringSync('${jsonEncode(result)}\n');
      stdout.writeln(
        '$name n=${result['n']} p50=${result['p50']} '
        'p90=${result['p90']} p99=${result['p99']} ${result['unit']}',
      );
    }
  }
}

/// Nearest-rank percentile of sorted [values].
double percentile(List<double> sorted, double p) =>
    sorted[((p / 100 * sorted.length).ceil() - 1).clamp(0, sorted.length - 1)];

double median(Iterable<double> values) =>
    percentile(values.toList()..sort(), 50);

double _round(double value) => double.parse(value.toStringAsFixed(3));

final class Series {
  final Map<String, Object?> meta;
  final String flutterVersion;

  Series(this.meta, this.flutterVersion);

  String get platform => meta['platform'] as String;
  String get profile => meta['profile'] as String;
  Map<String, Object?> get _before =>
      meta['host_before'] as Map<String, Object?>;
  Map<String, Object?> get _after => meta['host_after'] as Map<String, Object?>;
  Map<String, Object?> get _device => meta['device'] as Map<String, Object?>;

  Map<String, Object?> _common({
    required String measurement,
    required String? workflow,
    required bool exposureLogging,
    required Map<String, double> phases,
    required List<double> samples,
    required String unit,
  }) {
    final sorted = samples.toList()..sort();
    final runtimeName = platform == 'ios'
        ? '${_device['name']} simulator, '
              '${(_device['runtime'] as String).split('.').last}, '
              'Flutter $flutterVersion; build: debug (JIT), simulator; '
              'not comparable to Android release or to devices'
        : '${_device['avd']} emulator, API ${_device['sdk']}, '
              '${_device['abi']}, Flutter $flutterVersion release build (AOT)';
    return {
      'sdk': 'flutter',
      'sdk_version': _sdkVersion,
      'sdk_commit': _sdkCommit,
      'host': {
        'model': _before['model'],
        'cpu': _before['cpu'],
        'cores': _before['ncpu'],
        'memory_gb': (_before['memsize_bytes'] as int) / (1 << 30),
        'os': _before['os'],
      },
      'runtime': {
        'kind': platform == 'ios' ? 'simulator' : 'emulator',
        'name': runtimeName,
        'cpu_limit': platform == 'ios' ? null : 4,
        'memory_limit_mb': platform == 'ios' ? null : 4096,
      },
      'network': {
        'kind': 'staging-cdn',
        'endpoint': 'preview.ff-cdn.datad0g.com',
        'rtt_ms': _round(_before['tcp_connect_ms'] as double),
        'throttle': null,
      },
      'profile': profile,
      'measurement': measurement,
      'workflow': workflow,
      'exposure_logging': exposureLogging,
      'phases': {
        for (final MapEntry(:key, :value) in phases.entries) key: _round(value),
      },
      'n': sorted.length,
      'p50': _round(percentile(sorted, 50)),
      'p90': _round(percentile(sorted, 90)),
      'p99': _round(percentile(sorted, 99)),
      'unit': unit,
      'started_at': meta['started_at'],
      'load_avg_before': _before['load_avg_1m'],
      'load_avg_after': _after['load_avg_1m'],
    };
  }

  (String, Map<String, Object?>)? timeToReady(
    String measurement,
    List<Map<String, Object?>> runs,
  ) {
    final ok = [
      for (final run in runs)
        if ((run['result'] as Map)['marks_us']
            case final Map<String, Object?> marks when marks['ready'] != null)
          (
            key: run['targeting_key'] as String,
            marks: marks.cast<String, int>(),
          ),
    ];
    if (ok.length != runs.length) {
      stderr.writeln(
        '$platform $profile $measurement: ${runs.length - ok.length} runs without READY',
      );
    }
    if (ok.isEmpty) return null;
    double ms(int us) => us / 1000;
    Iterable<double> span(String from, String to) => [
      for (final run in ok)
        if (run.marks[from] case final start?)
          if (run.marks[to] case final end?) ms(end - start),
    ];
    final phases = {
      'context_set': median([
        for (final run in ok) ms(run.marks['context_set']!),
      ]),
      'store_read': median(span('cache_read_start', 'cache_read_done')),
      'request_start': median([
        for (final run in ok) ms(run.marks['request_sent']!),
      ]),
      'fetch_headers': median(span('request_sent', 'response_headers')),
      'fetch': median(span('request_sent', 'response_received')),
      'parse': median(span('response_received', 'parse_done')),
      'store': median(span('parse_done', 'cache_written')),
      'ready_event': median(span('cache_written', 'ready')),
      if (ok.any((run) => run.marks['first_value'] != null))
        'first_value': median([
          for (final run in ok)
            if (run.marks['first_value'] case final value?) ms(value),
        ]),
      for (final key in {for (final run in ok) run.key})
        'ready_${key}_key': median([
          for (final run in ok)
            if (run.key == key) ms(run.marks['ready']!),
        ]),
    };
    return (
      '$platform-$profile-$measurement',
      _common(
        measurement: measurement,
        workflow: null,
        exposureLogging: true,
        phases: phases,
        samples: [for (final run in ok) ms(run.marks['ready']!)],
        unit: 'ms',
      ),
    );
  }

  List<(String, Map<String, Object?>)?> lookups(
    List<Map<String, Object?>> runs,
    Map<String, Object?> inputs,
  ) {
    final expected = {
      for (final workflow
          in (inputs['workflows'] as List).cast<Map<String, Object?>>())
        workflow['name']: workflow['expected_variant'],
    };
    final results = <(String, Map<String, Object?>)?>[];
    for (final run in runs) {
      final exposures = run['track_exposures'] as bool;
      final suffix = exposures ? 'exposure-on' : 'exposure-off';
      final result = run['result'] as Map<String, Object?>;
      if (result['error'] case final error?) {
        stderr.writeln('$platform $profile lookup $suffix failed: $error');
        continue;
      }
      List<double> samples(Map<String, Object?> item) =>
          (item['samples_ns'] as List)
              .cast<num>()
              .map((v) => v.toDouble())
              .toList();

      final lookups = (result['lookups'] as List).cast<Map<String, Object?>>();
      final valid = [
        for (final lookup in lookups)
          if ((lookup['details'] as Map)['error'] == null)
            lookup
          else
            _reject('lookup ${lookup['key']} $suffix: ${lookup['details']}'),
      ].nonNulls.toList();
      if (valid.isNotEmpty) {
        results.add((
          '$platform-$profile-lookup-$suffix',
          _common(
            measurement: 'lookup',
            workflow: null,
            exposureLogging: exposures,
            phases: {
              for (final lookup in valid)
                '${lookup['type']}_p50_ns': median(samples(lookup)),
            },
            samples: [for (final lookup in valid) ...samples(lookup)],
            unit: 'ns',
          ),
        ));
      }

      final workflows = (result['workflows'] as List)
          .cast<Map<String, Object?>>();
      final failed = <String>{};
      for (final workflow in workflows) {
        final name = workflow['name'] as String;
        final details = workflow['details'] as Map;
        final variant = details['variant'];
        if (workflow['context_error'] != null ||
            details['error'] != null ||
            variant != expected[name]) {
          failed.add(workflow['key'] as String);
          stderr.writeln(
            'MISMATCH $platform $profile $suffix $name: expected '
            '${expected[name]}, got $details ${workflow['context_error'] ?? ''}',
          );
        }
      }
      for (final workflow in workflows) {
        final key = workflow['key'] as String;
        if (workflow['samples_ns'] == null || failed.contains(key)) continue;
        results.add((
          '$platform-$profile-evaluation-$key-$suffix',
          _common(
            measurement: 'evaluation',
            workflow: key,
            exposureLogging: exposures,
            phases: {'total_ms': (workflow['total_us'] as int) / 1000},
            samples: samples(workflow),
            unit: 'ns',
          ),
        ));
      }
    }
    return results;
  }

  Null _reject(String message) {
    stderr.writeln('REJECTED $platform $profile $message');
    return null;
  }
}
