## 2.4.0-preview.1

### Breaking Changes

- The minimum supported versions are now Dart 3.10 and Flutter 3.38, so projects on older SDKs must upgrade before updating `datadog_dio`.
- iOS integration no longer supports Cocoapods; apps must build with Swift Package Manager enabled (`--enable-swift-package-manager`) to use `datadog_dio` on iOS.

### Features

- Distributed traces made through `DatadogDioInterceptor` can now include user and account IDs, improving sampling accuracy.
- Baggage header propagation (session.id, user.id, and account.id) for traced network requests can now be disabled, which is useful for sites with strict CSP or CORS restrictions.

## 2.3.0

### Features

- The version constraint on `datadog_flutter_plugin` has been loosened to allow v3 or v4.

## 2.2.0

* Capture HTTP request and response headers for RUM resources.

## 2.1.0

* Add RUM resource size tracking for chunked / streamed responses.

## 2.0.0

* Expose `DatadogDioInterceptor`. See [#906](https://github.com/DataDog/dd-sdk-flutter/issues/906)
* Update dio package for v3.

## 1.1.1

* Expose `DatadogDioInterceptor`. See [#906](https://github.com/DataDog/dd-sdk-flutter/issues/906)

## 1.1.0

* Support properly stopping Dio's `badResponse` exceptions.

## 1.0.0

* Initial release.
* Support tracking Dio requests via `Dio.addDatadogInterceptor`.
* Support custom attributes through `DatadogDioAttributeProvider`.
