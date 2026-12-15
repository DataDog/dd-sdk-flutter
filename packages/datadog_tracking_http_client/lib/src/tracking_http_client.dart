// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2019-2022 Datadog, Inc.

// ignore_for_file: invalid_use_of_internal_member

import 'dart:async';
import 'dart:convert';
import 'dart:io';

import 'package:datadog_flutter_plugin/datadog_flutter_plugin.dart';
import 'package:datadog_flutter_plugin/datadog_internal.dart';
import 'package:uuid/uuid.dart';

import 'tracking_http_client_plugin.dart';

/// Overrides to supply the [DatadogTrackingHttpClient] instead of the default
/// HttpClient
///
/// This overrides class is setup automatically on [HttpOverrides.global] if you
/// enable HTTP tracking using [TrackingExtension.enableHttpTracking].
class DatadogTrackingHttpOverrides extends HttpOverrides {
  final DatadogSdk datadogSdk;
  final DdHttpTrackingPluginConfiguration configuration;
  final HttpOverrides? existingOverrides;

  DatadogTrackingHttpOverrides(
    this.datadogSdk,
    this.configuration,
    this.existingOverrides,
  );

  @override
  HttpClient createHttpClient(SecurityContext? context) {
    var innerClient =
        existingOverrides?.createHttpClient(context) ??
        super.createHttpClient(context);
    return DatadogTrackingHttpClient(datadogSdk, configuration, innerClient);
  }
}

/// A wrapper around HttpClient that supports tracking network requests and
/// sending them to Datadog
///
/// If the RUM feature is enabled, the SDK will send information about RUM
/// Resources (calling [DatadogRum.startResource], [DatadogRum.stopResource], and
/// [DatadogRum.stopResourceWithErrorInfo] for all intercepted requests.
///
/// The SDK will also create a tracing Span for each 1st-party request, and add
/// extra HTTP headers to further propagate the trace. The percentage of
/// resources traced in this way is determined by
/// [DatadogRumConfiguration.traceSampleRate].
///
/// To specify which hosts are 1st party (and therefore should have tracing
/// Spans sent), see [DatadogConfiguration.firstPartyHostsWithTracingHeaders].
///
/// Unlike [DatadogClient], the DatadogTrackingHttpClient is able to override
/// all network operations that use [HttpClient], which includes requests made
/// by Flutter and other popular networking libraries (like http and Dio).
/// However, it is not able to intercept calls made from native packages like
/// `cupertino_http` and `cronet_http`, which should instead use
/// [DatadogClient].
///
/// DatadogTrackingHttpClient and [DatadogClient] can be used together if needed,
/// and will not interfere with each other.
///
/// See also [DatadogClient].
class DatadogTrackingHttpClient implements HttpClient {
  final Uuid uuid = const Uuid();
  final DatadogSdk datadogSdk;
  final DdHttpTrackingPluginConfiguration configuration;
  final HttpClient innerClient;

  DatadogTrackingHttpClient(
    this.datadogSdk,
    this.configuration,
    this.innerClient,
  );

  @override
  Future<HttpClientRequest> open(
    String method,
    String host,
    int port,
    String path,
  ) {
    // This implementation is copied from http_impl.dart in dart:io, essentially
    // stripping out the query from the path. All roads eventually lead to
    // _openUrl
    const int hashMark = 0x23;
    const int questionMark = 0x3f;
    int fragmentStart = path.length;
    int queryStart = path.length;
    for (int i = path.length - 1; i >= 0; i--) {
      var char = path.codeUnitAt(i);
      if (char == hashMark) {
        fragmentStart = i;
        queryStart = i;
      } else if (char == questionMark) {
        queryStart = i;
      }
    }
    String? query;
    if (queryStart < fragmentStart) {
      query = path.substring(queryStart + 1, fragmentStart);
      path = path.substring(0, queryStart);
    }
    Uri uri = Uri(
      scheme: 'http',
      host: host,
      port: port,
      path: path,
      query: query,
    );
    return _openUrl(method, uri);
  }

  Future<HttpClientRequest> _openUrl(String method, Uri url) async {
    String? rumKey;
    final rum = datadogSdk.rum;

    if (rum != null) {
      bool shouldTrack = _shouldTrackUrl(url);
      if (shouldTrack) {
        try {
          // Assign rumKey only after the resource starts, so that if tracking
          // throws, the request goes out untracked.
          final rumHttpMethod = rumMethodFromMethodString(method);
          final key = uuid.v1();
          rum.startResource(key, rumHttpMethod, url.toString());
          rumKey = key;
        } catch (e, st) {
          datadogSdk.internalLogger.sendToDatadog(
            '$DatadogTrackingHttpClient encountered an error while attempting'
            ' to track an _openUrl call: $e',
            st,
            e.runtimeType.toString(),
          );
        }
      }
    }

    HttpClientRequest request;
    Map<String, Object?> userAttributes = {};
    try {
      request = await innerClient.openUrl(method, url);
      request = _DatadogTrackingHttpRequest(
        this,
        request,
        rumKey,
        userAttributes,
      );
      if (rum != null && rumKey != null) {
        configuration.clientListener?.requestStarted(
          resourceKey: rumKey,
          request: request,
          userAttributes: userAttributes,
        );
      }
    } catch (e) {
      if (rum != null && rumKey != null) {
        rum.stopResourceWithErrorInfo(
          rumKey,
          e.toString(),
          datadogSdk.resolveErrorType(e),
          userAttributes,
        );
      }
      rethrow;
    }

    return request;
  }

  bool _shouldTrackUrl(Uri url) {
    final urlString = url.toString();
    for (final pattern in configuration.ignoreUrlPatterns) {
      if (pattern.hasMatch(urlString)) {
        return false;
      }
    }
    return true;
  }

  @override
  set connectionFactory(
    Future<ConnectionTask<Socket>> Function(
      Uri url,
      String? proxyHost,
      int? proxyPort,
    )?
    f,
  ) => innerClient.connectionFactory = f;

  @override
  set keyLog(Function(String line)? callback) => innerClient.keyLog = callback;

  @override
  bool get autoUncompress => innerClient.autoUncompress;
  @override
  set autoUncompress(bool value) => innerClient.autoUncompress = value;

  @override
  Duration? get connectionTimeout => innerClient.connectionTimeout;
  @override
  set connectionTimeout(Duration? value) =>
      innerClient.connectionTimeout = value;

  @override
  Duration get idleTimeout => innerClient.idleTimeout;
  @override
  set idleTimeout(Duration value) => innerClient.idleTimeout = value;

  @override
  int? get maxConnectionsPerHost => innerClient.maxConnectionsPerHost;
  @override
  set maxConnectionsPerHost(int? value) =>
      innerClient.maxConnectionsPerHost = value;

  @override
  String? get userAgent => innerClient.userAgent;
  @override
  set userAgent(String? value) => innerClient.userAgent = value;

  @override
  void addCredentials(
    Uri url,
    String realm,
    HttpClientCredentials credentials,
  ) {
    innerClient.addCredentials(url, realm, credentials);
  }

  @override
  void addProxyCredentials(
    String host,
    int port,
    String realm,
    HttpClientCredentials credentials,
  ) {
    innerClient.addProxyCredentials(host, port, realm, credentials);
  }

  @override
  set authenticate(
    Future<bool> Function(Uri url, String scheme, String? realm)? f,
  ) => innerClient.authenticate = f;

  @override
  set authenticateProxy(
    Future<bool> Function(String host, int port, String scheme, String? realm)?
    f,
  ) => innerClient.authenticateProxy = f;

  @override
  set badCertificateCallback(
    bool Function(X509Certificate cert, String host, int port)? callback,
  ) => innerClient.badCertificateCallback = callback;

  @override
  void close({bool force = false}) {
    innerClient.close(force: force);
  }

  @override
  Future<HttpClientRequest> delete(String host, int port, String path) =>
      open('delete', host, port, path);

  @override
  Future<HttpClientRequest> deleteUrl(Uri url) => _openUrl('delete', url);

  @override
  set findProxy(String Function(Uri url)? f) => innerClient.findProxy = f;

  @override
  Future<HttpClientRequest> get(String host, int port, String path) =>
      open('get', host, port, path);

  @override
  Future<HttpClientRequest> getUrl(Uri url) => _openUrl('get', url);

  @override
  Future<HttpClientRequest> head(String host, int port, String path) =>
      open('head', host, port, path);

  @override
  Future<HttpClientRequest> headUrl(Uri url) => _openUrl('head', url);

  @override
  Future<HttpClientRequest> openUrl(String method, Uri url) =>
      _openUrl(method, url);

  @override
  Future<HttpClientRequest> patch(String host, int port, String path) =>
      open('patch', host, port, path);

  @override
  Future<HttpClientRequest> patchUrl(Uri url) => _openUrl('patch', url);

  @override
  Future<HttpClientRequest> post(String host, int port, String path) =>
      open('post', host, port, path);

  @override
  Future<HttpClientRequest> postUrl(Uri url) => _openUrl('post', url);

  @override
  Future<HttpClientRequest> put(String host, int port, String path) =>
      open('put', host, port, path);

  @override
  Future<HttpClientRequest> putUrl(Uri url) => _openUrl('put', url);
}

class _DatadogTrackingHttpRequest implements HttpClientRequest {
  final DatadogTrackingHttpClient client;
  final HttpClientRequest innerContext;
  final String? rumKey;
  final Map<String, Object?> userAttributes;

  TracingContext? _tracingContext;
  bool _headersInjected = false;

  _DatadogTrackingHttpRequest(
    this.client,
    this.innerContext,
    this.rumKey,
    this.userAttributes,
  ) {
    // Don't bother trying to inject headers if we don't have a rum key
    _headersInjected = rumKey == null;
  }

  @override
  Future<HttpClientResponse> get done => _wrapResponse(() => innerContext.done);

  @override
  Future<HttpClientResponse> close() =>
      _wrapResponse(() => innerContext.close());

  /// Injects tracing headers and captures request headers (when configured),
  /// then starts the inner future via [startInner]. The inner future must be
  /// passed as a thunk so [HttpClientRequest.close] / `.done` are not invoked
  /// before headers are injected — calling `close()` finalises the request
  /// and sends it, so any header injection after that would be lost.
  Future<HttpClientResponse> _wrapResponse(
    Future<HttpClientResponse> Function() startInner,
  ) {
    _injectHeaders();
    final capturedRequestHeaders = rumKey != null
        ? _captureRequestHeaders()
        : null;

    return startInner().then(
      (value) => _DatadogTrackingHttpResponse(
        client,
        value,
        rumKey,
        _tracingContext,
        userAttributes,
        capturedRequestHeaders,
      ),
      onError: (Object e, StackTrace? st) {
        _onStreamError(e, st);
        throw e;
      },
    );
  }

  Map<String, List<String>>? _captureRequestHeaders() {
    final extractor = client.datadogSdk.rum?.resourceHeadersExtractor;
    if (extractor == null) return null;
    final map = <String, List<String>>{};
    innerContext.headers.forEach((name, values) {
      map[name] = values;
    });
    return map;
  }

  void _injectHeaders() {
    if (_headersInjected) return;

    // Regardless of the outcome here, don't try to track again.
    _headersInjected = true;

    final rum = client.datadogSdk.rum;
    try {
      final tracingHeaderTypes = client.datadogSdk.headerTypesForHost(
        innerContext.uri,
      );

      if (rum != null && tracingHeaderTypes.isNotEmpty) {
        // No tracing context, generate one ourselves
        _tracingContext ??= generateTracingContext(client.datadogSdk, rum);

        final newHeaders = <String, String>{};
        for (final headerType in tracingHeaderTypes) {
          injectTracingHeaders(
            _tracingContext!,
            headerType,
            newHeaders,
            contextInjection: rum.contextInjectionSetting,
            propagateBaggage: rum.propagateTraceBaggageSetting,
          );
        }
        // Because of the custom `HttpHeaders` type, we have to manually merge these headers.
        for (final entry in newHeaders.entries) {
          // Baggage headers should be merged, existing headers should not be replaced
          if (entry.key == 'baggage') {
            // This ends up regenerating the baggage from context, but that should be fine,
            // as injecting multiple different header types would do the same thing.
            final baggageValue = headers['baggage']?.firstOrNull;
            headers.set(
              'baggage',
              mergeW3CBaggageHeader(_tracingContext!, baggageValue),
            );
          } else if (headers.value(entry.key) == null) {
            headers.add(entry.key, entry.value);
          }
        }
      }
    } catch (e, st) {
      client.datadogSdk.internalLogger.sendToDatadog(
        '$DatadogTrackingHttpClient encountered an error while attempting '
        ' to track an _openUrl call: $e',
        st,
        e.runtimeType.toString(),
      );
    }
  }

  void _onStreamError(Object e, StackTrace? st) {
    try {
      final rum = client.datadogSdk.rum;
      if (rumKey != null && rum != null) {
        var attributes = generateDatadogAttributes(
          _tracingContext,
          rum.traceSampleRate,
        );
        attributes = _mergeAttributes(attributes, userAttributes);
        rum.stopResourceWithErrorInfo(
          rumKey!,
          e.toString(),
          client.datadogSdk.resolveErrorType(e),
          attributes,
        );
      }
    } catch (e, st) {
      client.datadogSdk.internalLogger.sendToDatadog(
        '$DatadogTrackingHttpClient encountered an error attempting to report a stream error; $e',
        st,
        e.runtimeType.toString(),
      );
    }
  }

  @override
  bool get bufferOutput => innerContext.bufferOutput;
  @override
  set bufferOutput(bool value) => innerContext.bufferOutput = value;

  @override
  int get contentLength => innerContext.contentLength;
  @override
  set contentLength(int value) => innerContext.contentLength = value;

  @override
  Encoding get encoding => innerContext.encoding;
  @override
  set encoding(Encoding value) => innerContext.encoding = value;

  @override
  bool get followRedirects => innerContext.followRedirects;
  @override
  set followRedirects(bool value) => innerContext.followRedirects = value;

  @override
  int get maxRedirects => innerContext.maxRedirects;
  @override
  set maxRedirects(int value) => innerContext.maxRedirects = value;

  @override
  bool get persistentConnection => innerContext.persistentConnection;
  @override
  set persistentConnection(bool value) =>
      innerContext.persistentConnection = value;

  @override
  void abort([Object? exception, StackTrace? stackTrace]) =>
      innerContext.abort(exception, stackTrace);

  @override
  void add(List<int> data) => innerContext.add(data);

  @override
  void addError(Object error, [StackTrace? stackTrace]) =>
      innerContext.addError(error, stackTrace);

  @override
  Future<dynamic> addStream(Stream<List<int>> stream) {
    _injectHeaders();

    return innerContext.addStream(stream);
  }

  @override
  HttpConnectionInfo? get connectionInfo => innerContext.connectionInfo;

  @override
  List<Cookie> get cookies => innerContext.cookies;

  @override
  Future<dynamic> flush() => innerContext.flush();

  @override
  HttpHeaders get headers => innerContext.headers;

  @override
  String get method => innerContext.method;

  @override
  Uri get uri => innerContext.uri;

  @override
  void write(Object? object) {
    _injectHeaders();

    innerContext.write(object);
  }

  @override
  void writeAll(Iterable<dynamic> objects, [String separator = '']) {
    _injectHeaders();

    innerContext.writeAll(objects, separator);
  }

  @override
  void writeCharCode(int charCode) {
    _injectHeaders();

    innerContext.writeCharCode(charCode);
  }

  @override
  void writeln([Object? object = '']) {
    _injectHeaders();

    innerContext.writeln(object);
  }
}

class _DatadogTrackingHttpResponse extends Stream<List<int>>
    implements HttpClientResponse {
  final DatadogTrackingHttpClient client;
  final HttpClientResponse innerResponse;
  final String? rumKey;
  final TracingContext? tracingContext;
  final Map<String, Object?> userAttributes;
  final Map<String, List<String>>? capturedRequestHeaders;
  Object? lastError;
  int? bytesReceived;

  _DatadogTrackingHttpResponse(
    this.client,
    this.innerResponse,
    this.rumKey,
    this.tracingContext,
    this.userAttributes,
    this.capturedRequestHeaders,
  );

  @override
  StreamSubscription<List<int>> listen(
    void Function(List<int> event)? onData, {
    Function? onError,
    void Function()? onDone,
    bool? cancelOnError,
  }) {
    // Track the response in a transformer so the resource still finishes when
    // the subscription's handlers are replaced, as `drain` and `asFuture` do.
    final trackedResponse =
        StreamTransformer<List<int>, List<int>>.fromHandlers(
          handleData: (data, sink) {
            bytesReceived = (bytesReceived ?? 0) + data.length;
            sink.add(data);
          },
          handleError: (error, stackTrace, sink) {
            _onError(error, stackTrace);
            sink.addError(error, stackTrace);
          },
          handleDone: (sink) {
            _onFinish();
            sink.close();
          },
        ).bind(innerResponse);
    return trackedResponse.listen(
      onData,
      cancelOnError: cancelOnError,
      onError: (Object e, StackTrace st) {
        if (onError == null) {
          return;
        }
        if (onError is void Function(Object, StackTrace)) {
          onError(e, st);
        } else if (onError is void Function(Object)) {
          onError(e);
        } else {
          client.datadogSdk.internalLogger.warn(
            "Tracking HTTP client intercepted an error, but doesn't recognize the `onError` callback."
            ' Expected either `void Function(Object, StackTrace)` or `void Function(Object)`.',
          );
        }
      },
      onDone: onDone,
    );
  }

  // Set an error if one occurs during the stream. Note that only the last
  // error will be sent.
  void _onError(Object error, StackTrace? stackTrace) {
    lastError = error;
    try {
      final rum = client.datadogSdk.rum;
      if (rumKey != null && rum != null) {
        var attributes = generateDatadogAttributes(
          tracingContext,
          rum.traceSampleRate,
        );
        client.configuration.clientListener?.responseFinished(
          resourceKey: rumKey!,
          response: this,
          userAttributes: userAttributes,
          error: lastError,
        );
        attributes = _mergeAttributes(attributes, userAttributes);
        rum.stopResourceWithErrorInfo(
          rumKey!,
          lastError.toString(),
          client.datadogSdk.resolveErrorType(error),
          attributes,
        );
      }
    } catch (e, st) {
      client.datadogSdk.internalLogger.sendToDatadog(
        '$DatadogTrackingHttpClient encountered an error while attempting '
        'to report a resource error',
        st,
        e.runtimeType.toString(),
      );
    }
  }

  void _onFinish() {
    try {
      final statusCode = innerResponse.statusCode;

      final rum = client.datadogSdk.rum;
      if (rumKey != null && rum != null) {
        // Error'd streams are already closed
        if (lastError == null) {
          var resourceType = resourceTypeFromContentType(headers.contentType);
          var size = innerResponse.contentLength > 0
              ? innerResponse.contentLength
              : bytesReceived;
          var attributes = generateDatadogAttributes(
            tracingContext,
            rum.traceSampleRate,
          );
          client.configuration.clientListener?.responseFinished(
            resourceKey: rumKey!,
            response: this,
            userAttributes: userAttributes,
          );
          attributes = _mergeAttributes(attributes, userAttributes);
          final extractor = rum.resourceHeadersExtractor;
          if (extractor != null) {
            final responseHeaderMap = <String, List<String>>{};
            innerResponse.headers.forEach((name, values) {
              responseHeaderMap[name] = values;
            });
            final headerAttrs = extractor.toResourceAttributes(
              capturedRequestHeaders ?? const {},
              responseHeaderMap,
            );
            attributes = _mergeAttributes(attributes, headerAttrs);
          }
          rum.stopResource(rumKey!, statusCode, resourceType, size, attributes);
        }
      }
    } catch (e, st) {
      client.datadogSdk.internalLogger.sendToDatadog(
        '$DatadogTrackingHttpClient encountered an error while attempting '
        ' to finish a resource',
        st,
        e.runtimeType.toString(),
      );
    }
  }

  @override
  X509Certificate? get certificate => innerResponse.certificate;

  @override
  HttpClientResponseCompressionState get compressionState =>
      innerResponse.compressionState;

  @override
  HttpConnectionInfo? get connectionInfo => innerResponse.connectionInfo;

  @override
  int get contentLength => innerResponse.contentLength;

  @override
  List<Cookie> get cookies => innerResponse.cookies;

  @override
  Future<Socket> detachSocket() {
    return innerResponse.detachSocket();
  }

  @override
  HttpHeaders get headers => innerResponse.headers;

  @override
  bool get isRedirect => innerResponse.isRedirect;

  @override
  bool get persistentConnection => innerResponse.persistentConnection;

  @override
  String get reasonPhrase => innerResponse.reasonPhrase;

  @override
  Future<HttpClientResponse> redirect([
    String? method,
    Uri? url,
    bool? followLoops,
  ]) {
    return innerResponse.redirect(method, url, followLoops);
  }

  @override
  List<RedirectInfo> get redirects => innerResponse.redirects;

  @override
  int get statusCode => innerResponse.statusCode;
}

Map<String, Object?> _mergeAttributes(
  Map<String, Object?> attrA,
  Map<String, Object?> attrB,
) {
  var result = Map.of(attrA);
  attrB.forEach((key, value) {
    result[key] = value;
  });
  return result;
}
