// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import 'dart:io';

/// The CI egress proxy, as `host:port`, that `tools/ci` passes to Android
/// integration tests. Empty outside CI.
const _ciHttpProxy = String.fromEnvironment('DD_CI_HTTP_PROXY');

/// Sends [HttpClient] requests to remote hosts through the CI egress proxy in
/// `DD_CI_HTTP_PROXY`, because Dart ignores the Android global proxy. Does
/// nothing when `DD_CI_HTTP_PROXY` is not set.
void installCiHttpProxyOverrides() {
  if (_ciHttpProxy.isEmpty) return;
  HttpOverrides.global = CiHttpProxyOverrides(
    _ciHttpProxy,
    HttpOverrides.current,
  );
}

/// [HttpOverrides] that wrap [existingOverrides] and route requests to remote
/// hosts through [proxy].
final class CiHttpProxyOverrides extends HttpOverrides {
  /// Hosts that stay direct: the device loopback, where the mock server
  /// listens, and the emulator's alias for the host loopback.
  static const directHosts = {'localhost', '127.0.0.1', '10.0.2.2'};

  /// The proxy as `host:port`.
  final String proxy;
  final HttpOverrides? existingOverrides;

  CiHttpProxyOverrides(this.proxy, [this.existingOverrides]);

  @override
  HttpClient createHttpClient(SecurityContext? context) =>
      (existingOverrides?.createHttpClient(context) ??
            super.createHttpClient(context))
        ..findProxy = findProxy;

  /// The [HttpClient.findProxy] result for [url].
  String findProxy(Uri url) =>
      directHosts.contains(url.host) ? 'DIRECT' : 'PROXY $proxy';
}
