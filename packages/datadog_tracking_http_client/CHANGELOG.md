# Changelog

## 3.4.0-preview.1

### Breaking Changes

- CocoaPods is no longer supported on iOS; apps must build using Swift Package Manager (`--enable-swift-package-manager`) instead.
- The minimum supported Dart SDK is now 3.10 and the minimum supported Flutter SDK is now 3.38; upgrade your project's SDK constraints before updating to this version.

### Features

- `RumHttpMethod` now includes `trace`, `options`, and `connect`, matching the methods supported by the native iOS and Android SDKs.
- Distributed trace headers can now include the current user and account id as part of baggage propagation, improving trace sampling.
- Baggage header propagation (session, user, and account ids) can now be disabled if it causes issues with CSP/CORS or other restrictions.
- Dependency version constraints are now relaxed, including major version updates, to support newer Dart and Flutter toolchains.

### Fixes

- HTTP requests using methods not recognized by `RumHttpMethod` (such as `OPTIONS`) no longer crash the tracking client; they are now tracked as `GET` and no longer leave orphaned RUM resources.
- `HttpClient.put(host, port, path)` now correctly sends a PUT request instead of POST, and `HttpClient.delete(host, port, path)` is now tracked and receives tracing headers.
- RUM resources are now correctly stopped when a response body is discarded via `drain()`, including when the underlying stream errors.
- HTTP resource errors now report a stable `error.type` (e.g. `SocketException`, `HttpException`) even in obfuscated release builds, instead of a minified class name that changed between builds, so error grouping, facets, and monitors based on `error.type` remain consistent.

## 3.3.0

### Features

- The version constraint on `datadog_flutter_plugin` has been loosened to allow v4 in addition to v3.

## 3.2.0

* Capture HTTP request and response headers for RUM resources.

## 3.1.0

* Add RUM resource size tracking for chunked / streamed responses.

## 3.0.1

* Properly depend on Datadog 3.0.

## 3.0.0

* Support automatic `dart:io` network tracking from background isolates.
* Support RUM context in trace headers.
* Support consistent sampling based on session ID.
* Update Kotlin version to 2.1.0.
* [Android] Fix `compileSdk` to be 35 on main package.
* Upgrade Android min versions for v3.
* [Web] Fix conversion of `List` to `JSArray` for Flutter Web.
* Support manual resource tracking on web.
* Support deterministic sampling decisions on distributed traces.
* Upgrade Android projects to AGP 8.6.0.

## 2.3.0

* Fix ignored URLs throwing an exception with a `clientListener`. See [#716](https://github.com/DataDog/dd-sdk-flutter/issues/716)
* Fix distributed tracing for Web.
* Upgrade Android build to SDK 34. See [#639](https://github.com/DataDog/dd-sdk-flutter/issues/639)
* Add the ability to ignore tracking on specific url patterns with `ignoreUrlPatterns` when using the attach configuration.
* Add support for `TraceContextInjection` configuration.

## 2.2.0

* Support 128-bit trace ids in distributed tracing.

## 2.1.2

* Constrain compatible `datadog_flutter_plugin` to <2.5.0

## 2.1.1

* Fix `_TypeError` when request URL is matched `ignoreUrlPatterns`. See [#590] (Thanks [@ronnnnn][])

## 2.1.0

* Add the ability to ignore tracking on specific url patterns with `ignoreUrlPatterns`.

## 2.0.0

* Update to v2.0 of Datadog SDKs

## 1.4.0

* Update version constraints to allow 1.x.x versions of the `http` package.

## 1.3.1

* Fix not exporting `DatadogTrackingHttpClientListener` from @ClaireDavis.

## 1.3.0

* Have `DatadogTrackingHttpClient` use `HttpOverrides.current` if they already exist. See [#424] 
* Added `attributeProvider` parameter to `DatadogClient` to allow users provide attributes for RUM Resources automatically created by `DatadogClient`.
* Added `DatadogTrackingHttpClientListener` to allow users to provide attributes for RUM Resources created by `DatadogTrackingHttpClient`.
* Fix rethrown execptions on `close` not having the correct stack trace.

## 1.2.1

* Fix an invalid assertion when processing stream errors. See [#355]

## 1.2.0

* Add methods for enabling the DatadogTrackingHttpClient in add-to-app scenarios.
* Send trace sample rate (`dd.rule_psr`) for APM's traffic ingestion control page.
* Added DatadogClient for use with the `http` pub package.
* Fix an issue where convenience methods on DatadogTrackingHttpClient weren't being tracked properly
* Support for OTel `b3` and W3C `tracecontext` header injection

## 1.1.0

* Minor documentation update to clarify 1.1.x / 1.0.x changes

## 1.1.0-rc.1

* Updated to use `datadog_flutter_plugin` 1.0.0-rc.1
* Added internal error reporting (telemetry)

## 1.0.1

* Stable release of 1.0.x

## 1.0.1-rc.1

* 💥 BREAKING - Set the 1.0.x line to be Dart 2.15 (Flutter 2.8) and below. If you are using Dart 2.17 (Flutter 3), use the 1.1.x line.
* Updated to use `datadog_flutter_plugin` 1.0.0-rc.1
* Added internal error reporting (telemetry)

## 1.0.1-beta.1

* Add methods for Dart 2.17, set minimum supported version to Dart 2.17

## 1.0.0-beta.2

* Decrease the SDK constraint from Dart 2.16 (Flutter 2.10) to Dart 2.15 (Flutter 2.8)

## 1.0.0-beta.1

* Removed using platform traces / spans in DatadogTrackingHttpClient

## 1.0.0-alpha.1

* Initial split of DatadogTrackingHttpClient into its own package

[#355]: https://github.com/DataDog/dd-sdk-flutter/issues/355
[#424]: https://github.com/DataDog/dd-sdk-flutter/issues/424
[#590]: https://github.com/DataDog/dd-sdk-flutter/pull/590
[@ronnnnn]: https://github.com/ronnnnn
