// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

// Drives the benchmark app on one iOS simulator or Android emulator.
//
// The app gets its job from this script over HTTP on port 8642 and posts its
// result back. Each series writes one raw JSON file to --out.

import 'dart:async';
import 'dart:convert';
import 'dart:io';
import 'dart:math';

import 'package:args/args.dart';

const _port = 8642;
const _lockPath = '/tmp/ffe-perf-mac.lock';
const _iosBundleId = 'com.datadoghq.ffePerfBenchmark';
const _androidPackage = 'com.datadoghq.ffe_perf_benchmark';

Future<void> main(List<String> arguments) async {
  final parser = ArgParser()
    ..addOption('platform', allowed: ['ios', 'android'], mandatory: true)
    ..addOption('device', help: 'Simulator UDID or adb serial.')
    ..addOption('inputs', mandatory: true, help: 'Benchmark inputs JSON.')
    ..addOption('profile', mandatory: true)
    ..addOption('mode', allowed: ['cold', 'warm', 'lookup'], mandatory: true)
    ..addOption('runs', defaultsTo: '50')
    ..addOption('iterations', defaultsTo: '100000')
    ..addOption('install', help: 'App bundle or APK to install first.')
    ..addOption('out', mandatory: true)
    ..addFlag('timed', defaultsTo: true, help: 'Require the Mac lock.');
  final args = parser.parse(arguments);

  if (args.flag('timed') && !Directory(_lockPath).existsSync()) {
    stderr.writeln('Timed runs need the lock at $_lockPath.');
    exitCode = 2;
    return;
  }

  final platform = args.option('platform')!;
  final device = platform == 'ios'
      ? IosSimulator(args.option('device') ?? 'booted')
      : AndroidEmulator(args.option('device'));
  final inputs =
      jsonDecode(File(args.option('inputs')!).readAsStringSync())
          as Map<String, Object?>;
  final profileName = args.option('profile')!;
  final profile =
      (inputs['profiles'] as Map)[profileName] as Map<String, Object?>;
  final mode = args.option('mode')!;
  final runs = int.parse(args.option('runs')!);
  final iterations = int.parse(args.option('iterations')!);

  if (args.option('install') case final path?) await device.install(path);

  final server = await JobServer.start();
  try {
    await waitForLoad();
    final meta = <String, Object?>{
      'platform': platform,
      'profile': profileName,
      'mode': mode,
      'started_at': DateTime.now().toUtc().toIso8601String(),
      'host_before': await hostSnapshot(),
      'device': await device.info(),
    };
    final records = <Map<String, Object?>>[];
    final repeatedKey = profile['repeated_key'] as String;
    final random = Random();

    Map<String, Object?> job({
      required String targetingKey,
      bool trackExposures = true,
    }) => {
      'mode': mode,
      'env': profile['env'],
      'client_token': clientToken(profile),
      'context': {
        'targeting_key': targetingKey,
        'attributes': profile['attributes'] ?? const {},
      },
      'probe': profile['probe'],
      if (mode == 'lookup') ...{
        'lookups': profile['lookups'],
        'workflows': profile['workflows'],
        'iterations': iterations,
      },
      'track_exposures': trackExposures,
    };

    Future<Map<String, Object?>> launch(
      Map<String, Object?> job, {
      required bool clearData,
    }) async {
      await device.stop();
      if (clearData) await device.clearData();
      await Future<void>.delayed(const Duration(seconds: 1));
      final result = server.serve(job);
      await device.launch();
      try {
        return await result.timeout(
          mode == 'lookup'
              ? const Duration(minutes: 15)
              : const Duration(seconds: 60),
        );
      } on TimeoutException {
        return {'error': 'timeout'};
      } finally {
        await device.stop();
      }
    }

    switch (mode) {
      case 'cold':
        for (var run = 0; run < runs; run++) {
          final repeated = run.isOdd;
          final key = repeated
              ? repeatedKey
              : 'bench-flutter-$platform-${random.nextInt(1 << 32).toRadixString(16)}-$run';
          final result = await launch(job(targetingKey: key), clearData: true);
          records.add({
            'run': run,
            'targeting_key': repeated ? 'repeated' : 'new',
            'result': result,
          });
          stdout.writeln('cold $run ${_summary(result)}');
        }
      case 'warm':
        final prime = await launch(
          job(targetingKey: repeatedKey),
          clearData: true,
        );
        meta['prime'] = prime;
        stdout.writeln('prime ${_summary(prime)}');
        for (var run = 0; run < runs; run++) {
          final result = await launch(
            job(targetingKey: repeatedKey),
            clearData: false,
          );
          records.add({
            'run': run,
            'targeting_key': 'repeated',
            'result': result,
          });
          stdout.writeln('warm $run ${_summary(result)}');
        }
      case 'lookup':
        for (final exposures in [true, false]) {
          final result = await launch(
            job(targetingKey: repeatedKey, trackExposures: exposures),
            clearData: true,
          );
          records.add({'track_exposures': exposures, 'result': result});
          stdout.writeln('lookup exposures=$exposures ${_summary(result)}');
        }
    }

    meta['finished_at'] = DateTime.now().toUtc().toIso8601String();
    meta['host_after'] = await hostSnapshot();
    final out = File('${args.option('out')}/$platform/$profileName-$mode.json')
      ..createSync(recursive: true)
      ..writeAsStringSync(
        const JsonEncoder.withIndent(
          ' ',
        ).convert({'meta': meta, 'runs': records}),
      );
    stdout.writeln('wrote ${out.path}');
  } finally {
    await server.close();
  }
}

String clientToken(Map<String, Object?> profile) {
  final name = profile['client_token_env'] as String;
  final token = Platform.environment[name];
  if (token == null || token.isEmpty) {
    throw StateError('Set $name to the client token.');
  }
  return token;
}

String _summary(Map<String, Object?> result) {
  if (result['error'] case final error?) return 'error: $error';
  final marks = (result['marks_us'] as Map?) ?? const {};
  final ready = marks['ready'];
  return 'ready=${ready == null ? '-' : '${(ready as int) / 1000} ms'} '
      'first_value=${marks['first_value']} status=${result['provider_status']}';
}

/// Serves one job at a time and completes with the app's result.
final class JobServer {
  final HttpServer _server;
  Map<String, Object?>? _job;
  Completer<Map<String, Object?>>? _result;

  JobServer._(this._server) {
    _server.listen(_handle);
  }

  static Future<JobServer> start() async =>
      JobServer._(await HttpServer.bind(InternetAddress.loopbackIPv4, _port));

  Future<Map<String, Object?>> serve(Map<String, Object?> job) {
    _job = job;
    return (_result = Completer()).future;
  }

  Future<void> _handle(HttpRequest request) async {
    switch (request.uri.path) {
      case '/job':
        final job = _job;
        _job = null;
        request.response.statusCode = job == null ? 409 : 200;
        request.response.write(jsonEncode(job));
      case '/result':
        final body = await utf8.decodeStream(request);
        final result = _result;
        _result = null;
        if (result != null && !result.isCompleted) {
          result.complete(jsonDecode(body) as Map<String, Object?>);
        }
      default:
        request.response.statusCode = 404;
    }
    await request.response.close();
  }

  Future<void> close() => _server.close(force: true);
}

Future<String> _run(String executable, List<String> arguments) async {
  final result = await Process.run(executable, arguments);
  return (result.stdout as String).trim();
}

/// Waits until the 1-minute load average is below 6.0.
Future<void> waitForLoad() async {
  while (true) {
    final load = double.parse(
      (await _run('sysctl', ['-n', 'vm.loadavg'])).split(RegExp(r'\s+'))[1],
    );
    if (load < 6.0) return;
    stdout.writeln('load average $load, waiting');
    await Future<void>.delayed(const Duration(seconds: 30));
  }
}

Future<Map<String, Object?>> hostSnapshot() async {
  final sysctl = (await _run('sysctl', [
    '-n',
    'machdep.cpu.brand_string',
    'hw.ncpu',
    'hw.memsize',
  ])).split('\n');
  final vmStat = await _run('vm_stat', []);
  final pageSize = int.parse(
    RegExp(r'page size of (\d+)').firstMatch(vmStat)!.group(1)!,
  );
  int pages(String name) =>
      int.parse(RegExp('$name:\\s+(\\d+)').firstMatch(vmStat)?.group(1) ?? '0');
  final load = (await _run('sysctl', [
    '-n',
    'vm.loadavg',
  ])).split(RegExp(r'\s+'));
  final connect = await _run('curl', [
    '-s',
    '-o',
    '/dev/null',
    '-w',
    '%{time_connect}',
    'https://preview.ff-cdn.datad0g.com/',
  ]);
  return {
    'time': DateTime.now().toUtc().toIso8601String(),
    'load_avg_1m': double.parse(load[1]),
    'model': await _run('sysctl', ['-n', 'hw.model']),
    'os':
        'macOS ${await _run('sw_vers', ['-productVersion'])} '
        '(${await _run('sw_vers', ['-buildVersion'])})',
    'tcp_connect_ms': double.parse(connect) * 1000,
    'uptime': await _run('uptime', []),
    'cpu': sysctl[0],
    'ncpu': int.parse(sysctl[1]),
    'memsize_bytes': int.parse(sysctl[2]),
    'free_memory_bytes': pages('Pages free') * pageSize,
    'inactive_memory_bytes': pages('Pages inactive') * pageSize,
    'power': (await _run('pmset', ['-g', 'batt'])).split('\n').first,
  };
}

abstract interface class Device {
  Future<void> install(String path);
  Future<void> stop();
  Future<void> clearData();
  Future<void> launch();
  Future<Map<String, Object?>> info();
}

final class IosSimulator implements Device {
  final String udid;

  IosSimulator(this.udid);

  Future<String> _simctl(List<String> arguments) =>
      _run('xcrun', ['simctl', ...arguments]);

  @override
  Future<void> install(String path) => _simctl(['install', udid, path]);

  @override
  Future<void> stop() => _simctl(['terminate', udid, _iosBundleId]);

  @override
  Future<void> clearData() async {
    final container = await _simctl([
      'get_app_container',
      udid,
      _iosBundleId,
      'data',
    ]);
    for (final path in [
      'Library/Application Support',
      'Library/Caches',
      'Documents',
      'tmp',
    ]) {
      final directory = Directory('$container/$path');
      if (directory.existsSync()) {
        for (final entry in directory.listSync()) {
          entry.deleteSync(recursive: true);
        }
      }
    }
  }

  @override
  Future<void> launch() => _simctl(['launch', udid, _iosBundleId]);

  @override
  Future<Map<String, Object?>> info() async {
    final devices =
        jsonDecode(await _simctl(['list', 'devices', '-j']))['devices']
            as Map<String, Object?>;
    for (final MapEntry(key: runtime, value: list) in devices.entries) {
      for (final device in (list as List).cast<Map<String, Object?>>()) {
        if (device['udid'] == udid) {
          return {'udid': udid, 'name': device['name'], 'runtime': runtime};
        }
      }
    }
    return {'udid': udid};
  }
}

final class AndroidEmulator implements Device {
  final String? serial;

  AndroidEmulator(this.serial);

  Future<String> _adb(List<String> arguments) => _run('adb', [
    if (serial != null) ...['-s', serial!],
    ...arguments,
  ]);

  @override
  Future<void> install(String path) => _adb(['install', '-r', path]);

  @override
  Future<void> stop() => _adb(['shell', 'am', 'force-stop', _androidPackage]);

  @override
  Future<void> clearData() => _adb(['shell', 'pm', 'clear', _androidPackage]);

  @override
  Future<void> launch() =>
      _adb(['shell', 'am', 'start', '-n', '$_androidPackage/.MainActivity']);

  @override
  Future<Map<String, Object?>> info() async => {
    'serial': serial ?? await _adb(['get-serialno']),
    'avd': await _adb(['emu', 'avd', 'name']),
    'sdk': await _adb(['shell', 'getprop', 'ro.build.version.sdk']),
    'abi': await _adb(['shell', 'getprop', 'ro.product.cpu.abi']),
    'ncpu': await _adb(['shell', 'nproc']),
    'mem_total': await _adb(['shell', 'grep', 'MemTotal', '/proc/meminfo']),
  };
}
