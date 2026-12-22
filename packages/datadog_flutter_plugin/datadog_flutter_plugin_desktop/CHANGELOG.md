# Changelog

## 1.0.0-preview.2

### Features

- `RumHttpMethod` now includes `trace`, `options`, and `connect`, matching the HTTP methods supported by the native iOS and Android SDKs.
- Desktop platforms (Windows and Linux) now support `addFeatureFlagEvaluation`, matching the capability already available on other platforms.
- Distributed traces for network requests on desktop now automatically include user and account identifiers from the current context, improving session sampling accuracy for RUM.
- Added support for disabling propagation of baggage headers (session, user, and account identifiers) on outgoing network requests.
- Update to C++ SDK 0.11.0. For a complete list of changes, see the [C++ SDK CHANGELOG](https://github.com/DataDog/dd-sdk-cpp/blob/HEAD/CHANGELOG.md).
  - RUM now supports reporting feature flag evaluations so they can be surfaced in views and session data.
  - Data uploads now occur at more frequent intervals, consistent with the iOS and Android SDKs.
  - Fixed a bug where certain subnormal double values could be parsed incorrectly on some platforms.
  - Added support for the `uk1` Datadog site.

### Fixes

- Fixed a crash/instability during shutdown by ensuring feature handles are destroyed before the native core is destroyed.
- Handles created during SDK initialization are now properly cleaned up if initialization fails, preventing leaked native resources.
- HTTP requests using previously unrecognized methods (such as `OPTIONS`) no longer crash; they are now tracked as `RumHttpMethod.get` instead of causing the resource to be stopped without ever starting.
- Fixed an issue on desktop platforms where logs were sampled twice, resulting in fewer logs being sent than configured.
- Fixed an issue on desktop platforms where the `trackAnonymousUser` configuration option was not being applied.
- Updated desktop native bindings to work with the latest `dd-sdk-cpp` opaque configuration APIs, fixing compatibility issues when building for desktop platforms.
- Pinned the underlying C++ SDK dependency to version 0.8.1 on Windows and Linux to avoid breakages from rapid upstream changes.
- Fixed a Windows build issue by removing a workaround for `_UNICODE` function renaming that is no longer needed with the updated native SDK.

## 1.0.0-preview.1

### Features

- Initial release of `datadog_flutter_plugin_desktop`.
- Adds support for Windows and Linux desktop platforms, using `dd-sdk-cpp` via FFI bindings.
- Adds a data directory option to control where SDK data is stored on desktop, plus a `getSuggestedDesktopDataDirectory` helper for choosing an OS-appropriate location; by default the current working directory is used, and a warning is logged recommending a dedicated data directory for production apps.
- `DatadogConfiguration` now requires a `service` name to be explicitly set rather than falling back to a default based on the executable name.
