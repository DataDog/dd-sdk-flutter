# Changelog

## 2.2.0-preview.1

### Breaking Changes

- This package now requires Dart 3.10 and Flutter 3.38 or higher.

### Features

- You can now disable propagation of tracing baggage headers (`session.id`, `user.id`, and `account.id`) in gRPC requests, which is useful in environments with strict CSP/CORS restrictions.

### Fixes

- gRPC errors now report a stable `error.type` even in obfuscated builds, so grouping, facets, and monitors based on `error.type` no longer change on every build.

## 2.1.0

### Features

- The constraint on `grpc` has been widened to `>=3.0.2 <6.0.0`, allowing apps that require `grpc` 5.x (e.g. those using `protobuf` 6) to resolve dependencies without needing `dependency_overrides`.
- The version constraint on `datadog_flutter_plugin` has been loosened to allow v4, so projects upgrading to `datadog_flutter_plugin` v4 no longer need a dependency override.

* Support grpc 5.x. See [#1150](https://github.com/DataDog/dd-sdk-flutter/issues/1150).

## 2.0.0

* Support RUM context in trace headers.
* Support consistent sampling based on session ID.
* [Web] Fix conversion of `List` to `JSArray` for Flutter Web.
* Support deterministic sampling decisions on distributed traces.

## 1.2.0

* Support grpc 4.x. See [#704](https://github.com/DataDog/dd-sdk-flutter/issues/704).
* Add support for `TraceContextInjection` configuration.

## 1.1.0

* Support 128-bit trace ids in distributed tracing.

## 1.0.1

* Constrain compatible `datadog_flutter_plugin` to <2.5.0

# 1.0.0

* First official release.
* Update to v2.0 of Datadog SDKs.

## 1.0.0-beta.2

* Send trace sample rate (`_dd.rule_psr`) for APM's traffic ingestion control page.
* Support for OTel `b3` and W3C `tracecontext` header injection

## 1.0.0-beta.1

* Initial release of the gRPC client interceptor.
