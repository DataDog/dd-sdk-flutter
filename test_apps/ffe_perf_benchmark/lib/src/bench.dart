// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:datadog_flags/datadog_flags.dart';
import 'package:http/http.dart' as http;
import 'package:openfeature_dart_client_sdk/openfeature_dart_client_sdk.dart';

/// Monotonic marks in microseconds from [start]. The first value of each mark
/// wins, so repeated requests or cache writes keep their first timestamp.
final class Marks {
  final _clock = Stopwatch();
  final _values = <String, int>{};

  void start() => _clock
    ..reset()
    ..start();

  void mark(String name) =>
      _values.putIfAbsent(name, () => _clock.elapsedMicroseconds);

  Map<String, int> toJson() => Map.of(_values);
}

/// Marks the precompute request start, the response headers, and the end of
/// the response body.
final class TimingHttpClient extends http.BaseClient {
  final http.Client _inner;
  final Marks _marks;
  int responseBytes = 0;

  TimingHttpClient(this._inner, this._marks);

  @override
  Future<http.StreamedResponse> send(http.BaseRequest request) async {
    if (!request.url.path.endsWith('/precompute-assignments')) {
      return _inner.send(request);
    }
    _marks.mark('request_sent');
    final response = await _inner.send(request);
    _marks.mark('response_headers');
    final body = response.stream
        .map((chunk) {
          responseBytes += chunk.length;
          return chunk;
        })
        .transform(
          StreamTransformer<List<int>, List<int>>.fromHandlers(
            handleDone: (sink) {
              _marks.mark('response_received');
              sink.close();
            },
          ),
        );
    return http.StreamedResponse(
      body,
      response.statusCode,
      contentLength: response.contentLength,
      request: response.request,
      headers: response.headers,
      isRedirect: response.isRedirect,
      persistentConnection: response.persistentConnection,
      reasonPhrase: response.reasonPhrase,
    );
  }

  @override
  void close() => _inner.close();
}

/// Stores assignments as JSON files, as an application would to start from
/// the last known assignments.
///
/// The SDK writes the snapshot after it decodes the response and before
/// initialization returns, so the write start marks the end of parsing.
final class FileFlagsStore implements DatadogFlagsStore {
  final Directory directory;
  final Marks _marks;

  FileFlagsStore(this.directory, this._marks);

  File _file(String clientName) =>
      File('${directory.path}/ffe_$clientName.json');

  @override
  Future<FlagsData?> read(String clientName) async {
    _marks.mark('cache_read_start');
    final file = _file(clientName);
    if (!await file.exists()) {
      _marks.mark('cache_read_done');
      return null;
    }
    final json = jsonDecode(await file.readAsString()) as Map<String, Object?>;
    final data = FlagsData.fromJson(json);
    _marks.mark('cache_read_done');
    return data;
  }

  @override
  Future<void> write(String clientName, FlagsData data) async {
    _marks.mark('parse_done');
    await _file(
      clientName,
    ).writeAsString(jsonEncode(data.toJson()), flush: true);
    _marks.mark('cache_written');
  }

  @override
  Future<void> delete(String clientName) async {
    final file = _file(clientName);
    if (await file.exists()) await file.delete();
  }
}

/// Flag value types that OpenFeature exposes through `get*Details`.
enum FlagType {
  boolean,
  string,
  integer,
  double,
  object;

  static FlagType parse(String name) => switch (name) {
    'bool' || 'boolean' => boolean,
    'str' || 'string' => string,
    'int' || 'integer' => integer,
    'float' || 'number' || 'double' => double,
    'json' || 'structure' || 'object' => object,
    _ => throw ArgumentError.value(name, 'type'),
  };

  FlagEvaluationDetails<Object> evaluate(
    OpenFeatureClient client,
    String key,
    Object? defaultValue,
  ) => switch (this) {
    boolean => client.getBooleanDetails(key, defaultValue as bool? ?? false),
    string => client.getStringDetails(key, defaultValue as String? ?? ''),
    integer => client.getIntegerDetails(
      key,
      (defaultValue as num?)?.toInt() ?? 0,
    ),
    double => client.getDoubleDetails(
      key,
      (defaultValue as num?)?.toDouble() ?? 0,
    ),
    object => client.getStructureDetails(
      key,
      (defaultValue as Map?)?.cast<String, Object?>() ?? const {},
    ),
  };

  ResolutionDetails<Object?> resolve(
    DatadogProvider provider,
    String key,
    EvaluationContext context,
  ) => switch (this) {
    boolean => provider.resolveBooleanValue(key, false, context),
    string => provider.resolveStringValue(key, '', context),
    integer => provider.resolveIntegerValue(key, 0, context),
    double => provider.resolveDoubleValue(key, 0, context),
    object => provider.resolveStructureValue(key, const {}, context),
  };
}

/// A flag evaluation the host asks for.
final class FlagCase {
  final String name;
  final String key;
  final FlagType type;
  final Object? defaultValue;
  final EvaluationContext? context;

  /// Whether to time the evaluation. An untimed case only checks the value.
  final bool timed;

  FlagCase.fromJson(Map<String, Object?> json)
    : key = json['key'] as String,
      name = json['name'] as String? ?? json['key'] as String,
      type = FlagType.parse(json['type'] as String),
      defaultValue = json['default'],
      timed = json['timed'] as bool? ?? true,
      context = switch (json['context']) {
        final Map<String, Object?> context => contextFromJson(context),
        _ => null,
      };
}

EvaluationContext contextFromJson(Map<String, Object?> json) =>
    EvaluationContext(
      targetingKey: json['targeting_key'] as String?,
      attributes:
          (json['attributes'] as Map?)?.cast<String, Object?>() ?? const {},
    );

/// One benchmark launch, as sent by the host driver.
final class BenchJob {
  final String mode;
  final String clientToken;
  final String env;
  final EvaluationContext context;
  final FlagCase? probe;
  final List<FlagCase> lookups;
  final List<FlagCase> workflows;
  final bool trackExposures;
  final int iterations;
  final int batch;

  BenchJob.fromJson(Map<String, Object?> json)
    : mode = json['mode'] as String,
      clientToken = json['client_token'] as String,
      env = json['env'] as String,
      context = contextFromJson(json['context'] as Map<String, Object?>),
      probe = switch (json['probe']) {
        final Map<String, Object?> probe => FlagCase.fromJson(probe),
        _ => null,
      },
      lookups = _cases(json['lookups']),
      workflows = _cases(json['workflows']),
      trackExposures = json['track_exposures'] as bool? ?? true,
      iterations = json['iterations'] as int? ?? 100000,
      batch = json['batch'] as int? ?? 100;

  static List<FlagCase> _cases(Object? json) => [
    for (final item in (json as List?) ?? const [])
      FlagCase.fromJson((item as Map).cast<String, Object?>()),
  ];
}

/// Runs one [job] and returns the JSON result for the host.
Future<Map<String, Object?>> runJob(BenchJob job) async {
  final marks = Marks();
  final directory = await _appDataDirectory();
  final httpClient = TimingHttpClient(http.Client(), marks);
  final provider = DatadogProvider.fromConfiguration(
    DatadogFlagsConfiguration(
      datadogConfig: DatadogFlagsConfig(
        clientToken: job.clientToken,
        env: job.env,
        site: DatadogFlagsSite.us1Staging,
      ),
      httpClient: httpClient,
      store: FileFlagsStore(directory, marks),
      trackExposures: job.trackExposures,
    ),
  );
  final api = OpenFeatureAPI.instance;
  final events = <Map<String, Object?>>[];

  marks.start();
  final ready = Completer<void>();
  final subscription = provider.events.listen((event) {
    marks.mark(event.type.name);
    if (event.type == ProviderEventType.ready && !ready.isCompleted) {
      ready.complete();
    }
    events.add({'type': event.type.name, 'message': event.message});
  });
  final probe = job.probe;
  final firstValue = probe == null
      ? null
      : Timer.periodic(const Duration(milliseconds: 1), (timer) {
          if (probe.type.resolve(provider, probe.key, job.context).errorCode ==
              null) {
            marks.mark('first_value');
            timer.cancel();
          }
        });
  Object? initError;
  try {
    await api.setEvaluationContextAndWait(job.context);
    marks.mark('context_set');
    await api.setProviderAndWait(provider);
  } on Object catch (error) {
    initError = error;
  }
  marks.mark('provider_set_returned');
  // After the initialization timeout, the fetch continues and can still
  // make the provider ready.
  if (initError != null) {
    await ready.future
        .timeout(const Duration(seconds: 30))
        .catchError((Object _) {});
  }
  firstValue?.cancel();

  final client = api.getClient();
  final result = <String, Object?>{
    'mode': job.mode,
    'track_exposures': job.trackExposures,
    'marks_us': marks.toJson(),
    'response_bytes': httpClient.responseBytes,
    'provider_status': client.providerStatus.name,
    'init_error': initError?.toString(),
    'events': events,
    if (probe != null)
      'probe': _details(
        probe.type.evaluate(client, probe.key, probe.defaultValue),
      ),
  };

  if (job.mode == 'lookup') {
    result['lookups'] = [
      for (final lookup in job.lookups)
        _timeCase(client, lookup, job.iterations, job.batch),
    ];
    final workflows = <Map<String, Object?>>[];
    for (final workflow in job.workflows) {
      Object? contextError;
      if (workflow.context case final context?) {
        try {
          await api.setEvaluationContextAndWait(context);
        } on Object catch (error) {
          contextError = error;
        }
      }
      workflows.add({
        ..._timeCase(client, workflow, job.iterations, job.batch),
        'context_error': contextError?.toString(),
      });
    }
    result['workflows'] = workflows;
  }

  await subscription.cancel();
  await api.shutdown();
  return result;
}

/// Returns the app's private data directory without a platform plugin:
/// `Library/Application Support` on iOS and `files` on Android.
Future<Directory> _appDataDirectory() => Directory(
  '${Directory.systemTemp.parent.path}/'
  '${Platform.isIOS ? 'Library/Application Support' : 'files'}/ffe',
).create(recursive: true);

Map<String, Object?> _details(FlagEvaluationDetails<Object> details) => {
  'value': details.value,
  'variant': details.variant,
  'reason': details.reason,
  'error': details.errorCode?.name,
};

/// Times [iterations] calls in batches of [batch] and returns the time per
/// call of each batch in nanoseconds.
Map<String, Object?> _timeCase(
  OpenFeatureClient client,
  FlagCase flag,
  int iterations,
  int batch,
) {
  final first = flag.type.evaluate(client, flag.key, flag.defaultValue);
  if (!flag.timed) {
    return {'name': flag.name, 'key': flag.key, 'details': _details(first)};
  }
  var sink = 0;
  for (var i = 0; i < 1000; i++) {
    sink ^= flag.type.evaluate(client, flag.key, flag.defaultValue).hashCode;
  }
  final stopwatch = Stopwatch();
  final nanosPerTick = 1e9 / stopwatch.frequency;
  final samples = <double>[];
  final total = Stopwatch()..start();
  for (var done = 0; done < iterations; done += batch) {
    stopwatch
      ..reset()
      ..start();
    for (var i = 0; i < batch; i++) {
      sink ^= flag.type.evaluate(client, flag.key, flag.defaultValue).hashCode;
    }
    stopwatch.stop();
    samples.add(stopwatch.elapsedTicks * nanosPerTick / batch);
  }
  total.stop();
  return {
    'name': flag.name,
    'key': flag.key,
    'type': flag.type.name,
    'details': _details(first),
    'iterations': iterations,
    'batch': batch,
    'total_us': total.elapsedMicroseconds,
    'samples_ns': samples,
    'sink': sink,
  };
}

/// HTTP endpoint on the host that serves jobs and receives results.
final class BenchHost {
  final Uri base;

  BenchHost(this.base);

  /// The Android emulator reaches the host loopback at 10.0.2.2.
  factory BenchHost.forPlatform({int port = 8642}) => BenchHost(
    Uri.http('${Platform.isAndroid ? '10.0.2.2' : '127.0.0.1'}:$port'),
  );

  Future<BenchJob> fetchJob() async {
    final response = await http.get(base.replace(path: '/job'));
    return BenchJob.fromJson(jsonDecode(response.body) as Map<String, Object?>);
  }

  Future<void> postResult(Map<String, Object?> result) => http.post(
    base.replace(path: '/result'),
    headers: {'Content-Type': 'application/json'},
    body: jsonEncode(result),
  );
}
