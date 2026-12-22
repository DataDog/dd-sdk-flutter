# Changelog

## 1.0.0-preview.2

### Breaking Changes

- iOS and macOS builds no longer support CocoaPods; apps must build with Swift Package Manager (`--enable-swift-package-manager`) when integrating the native iOS SDK.

### Features

- RUM HTTP method tracking now supports `TRACE`, `OPTIONS`, and `CONNECT` requests, matching what the native iOS and Android SDKs support.
- Added support for disabling propagation of `session.id`, `user.id`, and `account.id` baggage headers in distributed tracing.
- RUM configuration telemetry now reports whether resource header tracking is enabled via `DatadogRumConfiguration.trackResourceHeaders`.
- Update to iOS SDK 3.23.0. For a complete list of changes, see the [iOS SDK CHANGELOG](https://github.com/DataDog/dd-sdk-ios/blob/HEAD/CHANGELOG.md).
  - Adds the anonymous user ID to trace spans.
  - Reduces how often full RUM view events are sent when view updates are enabled, reducing payload size.
  - Merges consecutive slow frame updates into a single report and only sends new or grown slow frames.
  - Fixes a crash that could occur when app launch vitals (TTID/TTFD) were recorded after the RUM session that received them was deallocated.
  - Fixes possible crashes and lost updates when user info, account info, or tracking consent APIs are called concurrently from multiple threads.
  - Fixes profiler crashes during process-exit cleanup and when memory allocation fails during sample aggregation.
  - Merges SDK baggage into existing first-party request headers during trace tracking instead of overwriting them.
  - Fixes RUM operation step events to report the active view's name.
  - Stops reporting watchdog terminations into a RUM session that has already been stopped.
  - Stops attributing crashes to a RUM session that has already been stopped.
  - Tracks RUM events and crashes on macOS even when no view is active, such as after the last window closes or in a menu bar app.
  - Adds support for the `unreal` source for cross-platform RUM events from Unreal Engine applications.
  - Stops reporting slow frames and slow rendering for RUM views on macOS and watchOS, where rendering is not yet measured.
  - Fixes attribution of a TTFD vital reported before TTID is written, so it is attached to the correct view.
  - Fixes profile sample timestamps after device sleep and avoids attaching app hangs and long tasks that were not sampled by the profiler.
  - Keeps capturing HTTP headers that fit within the limit even after an earlier header exceeds the 2 KB cap.

### Fixes

- Requests using an HTTP method not recognized by `RumHttpMethod` no longer crash; they are now tracked as `GET` instead.
- Fixed an issue where requests that failed to start a RUM resource (e.g. due to an unsupported method) could incorrectly be tracked or cause a resource to be stopped without ever starting.
- Removed the `trackBackgroundEvents` RUM configuration option on macOS builds, since macOS no longer supports it, preventing a build failure.

## 1.0.0-preview.1

### Features

- Initial release of `datadog_flutter_plugin_ios`, split out of `datadog_flutter_plugin` as a federated plugin package.
- Adds macOS support by reusing the existing iOS implementation, built on `dd-sdk-ios`.
- Raises the minimum supported iOS version to iOS 15.
- Requires a minimum of Dart 3.10 and Flutter 3.38.
- Requires explicitly setting a `service` name when configuring Datadog; the SDK no longer guesses a default value.
- Renames RUM's `featureOperations` APIs to `operations` to align with the latest native SDK naming.
