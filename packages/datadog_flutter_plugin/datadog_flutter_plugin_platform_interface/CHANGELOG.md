# Changelog

## 1.0.0-preview.2

### Breaking Changes

- iOS support now requires Swift Package Manager; Cocoapods is no longer supported for integrating the native iOS SDK.

### Features

- RUM event mappers (`viewEventMapper`, `actionEventMapper`, `resourceEventMapper`, `errorEventMapper`, `longTaskEventMapper`) now apply to RUM events on Web, allowing apps to redact or drop RUM events before they are sent from the browser.
- `RumHttpMethod` now includes `trace`, `options`, and `connect` values, matching the HTTP methods supported by the native iOS and Android SDKs.
- Added the ability to disable propagation of tracing baggage headers (session.id, user.id, account.id), which can help avoid CSP/CORS issues, particularly on Web.
- Default resource header capture now includes `cf-cache-status` and `x-vercel-cache` in addition to `x-cache`.
- RUM configuration telemetry now reports whether `DatadogRumConfiguration.trackResourceHeaders` is enabled.

### Fixes

- Fixed parsing of RUM events captured from the Browser SDK, which previously failed because fields like `view.crash`, `connectivity.interfaces`, `resource.method`, and view `service`/`version` were missing and are now given sensible defaults.
- HTTP requests using methods not recognized by `rumMethodFromMethodString` are now reported as `RumHttpMethod.get` instead of throwing a `StateError`.

## 1.0.0-preview.1

### Features

- Introduces `datadog_flutter_plugin_platform_interface`, the shared platform interface powering the Datadog Flutter Plugin's federated architecture, enabling platform-specific implementations to be released and maintained independently of the main package.
- `DatadogConfiguration` now requires a `service` name to be explicitly set rather than relying on a platform-specific default.
- Raises minimum supported versions to Dart 3.10 and Flutter 3.38, relaxes overly strict dependency version constraints, and updates some dependencies to new major versions, enabling upgrades to newer Objective-C, JNI, and FFI tooling.
- RUM APIs now use the new `operations` naming instead of the previous `featureOperations` terminology, aligning with the native SDKs.
- Desktop platforms can now specify a custom directory for storing SDK data through a new configuration option, with a helper function `getSuggestedDesktopDataDirectory` to get an appropriate default location outside the current working directory.
