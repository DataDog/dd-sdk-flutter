# Changelog

## 1.0.0-preview.2

### Features

- RUM HTTP method tracking now supports `TRACE`, `OPTIONS`, and `CONNECT` methods on Android, matching the native SDK's supported methods.
- Added support for disabling the propagation of tracing baggage headers (such as `session.id`, `user.id`, and `account.id`), which is useful for avoiding CSP/CORS issues caused by unexpected headers.
- Update to Android SDK 3.17.0. For a complete list of changes, see the [Android SDK CHANGELOG](https://github.com/DataDog/dd-sdk-android/blob/HEAD/CHANGELOG.md).
  - Fixes `tracestate` header parsing in distributed tracing.
  - Fixes a crash and dropped events when reading storage batches under certain error conditions.
  - Fixes view lifecycle and attribute handling on session renewal and `stopSession`, including keeping global attributes and restarting the active view correctly.
  - Fixes fragment view tracking so views are stopped correctly when fragments or their activities are removed/stopped.
  - Timestamps resource errors at the time of failure instead of when they are reported.
  - Fixes a thread-safety issue affecting app startup detection.
  - Ignores attribute updates sent to views that have already stopped.
  - Fixes a crash that could occur when reading certain system settings.
  - Fixes a memory leak in slow frames tracking.
  - Fixes action tracking on Compose 1.13.
  - Guards profiling startup against missing system profiling support on some Android 15/16 devices.
  - Prevents continuous profiling from unexpectedly restarting after being stopped.
  - Fixes NDK crash reporting to avoid interfering with Mono-managed fault signals.
  - Sends a full view update periodically instead of only partial updates, improving view data reliability.
  - Compresses profiling trace uploads and reduces memory usage when handling large profiles.
  - Reduces memory usage during trace/profile and resource monitoring operations.
  - Improves crash stack recovery on arm64 devices for code without unwind tables.
  - Bumps OkHttp to block compromised certificates (security fix).
  - Fixes slow frame continuity measurement and duration correction in partial view updates.
  - Clears pending RUM events when continuous profiling fails.
  - Adds `is_main_process` and `has_timeseries` information to RUM sessions, including for WebView RUM events.
  - Adds the `unreal` RUM source.
  - Stops background timeseries collection once a RUM session expires.
  - Drops stack sampling profiles that contain no stack samples instead of uploading empty data.

### Fixes

- Fixed Android crashes caused by leaking JNI references in `getContext` and in Android Session Replay, which could occur over time as the app ran.
- Resolved an Android build failure by updating the JNI bindings generator to support Kotlin 2.4 metadata.
- HTTP requests using methods not recognized by RUM (e.g. `OPTIONS`) no longer crash with a `StateError` and are now tracked as `GET` instead of being silently dropped.
- Fixed an internal test helper used for flushing pending events before Android SDK shutdown so that final events are no longer silently dropped in integration/E2E test scenarios.
- Internal RUM configuration telemetry now correctly reports `track_resource_headers` when `DatadogRumConfiguration.trackResourceHeaders` is enabled, so Datadog's telemetry data more accurately reflects SDK configuration.

## 1.0.0-preview.1

### Features

- Initial release of `datadog_flutter_plugin_android` as a standalone federated plugin package providing the Android platform implementation of the Datadog Flutter Plugin, enabling Android-specific fixes and releases independent of other platforms.
- Configuring the Datadog SDK now requires an explicit `service` name instead of relying on a guessed default.
- Requires a minimum of Dart 3.10 and Flutter 3.38, enabling support for the latest Objective-C, JNI, and FFI libraries.
- Relaxes version constraints on several dependencies, allowing wider version ranges to be used.
