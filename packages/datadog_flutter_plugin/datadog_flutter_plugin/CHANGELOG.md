# Changelog

## 4.0.0-preview.2

### Breaking Changes

- iOS integration no longer supports Cocoapods; apps must now build using Swift Package Manager (`--enable-swift-package-manager`) instead.

### Features

- WebView content embedded in Flutter apps (via the Browser SDK) is now captured as part of Flutter Session Replay on both iOS and Android, so the WebView's area is rendered in the session replay player instead of appearing empty.
- Added `DatadogSdk.addErrorTypeResolver` and `resolveErrorType`, letting apps and integrations register resolvers that keep `error.type` stable across obfuscated (`--obfuscate`) builds instead of relying on minified `runtimeType` names.
- Added the ability to disable propagation of baggage headers (such as `session.id`, `user.id`, and `account.id`) during distributed tracing, which is useful when strict CSP or CORS policies would otherwise reject these headers.
- On Web, RUM event mappers configured on `DatadogRumConfiguration` (`viewEventMapper`, `actionEventMapper`, `resourceEventMapper`, `errorEventMapper`, and `longTaskEventMapper`) are now applied before events leave the browser, matching existing mobile behavior.
- `RumHttpMethod` now supports `trace`, `options`, and `connect`, matching what the native iOS and Android SDKs track.
- `ResourceHeadersExtractor` now captures the `cf-cache-status` and `x-vercel-cache` response headers by default.

### Fixes

- `error.type` for errors reported via resource errors or `addError` is now resolved consistently in obfuscated builds, preventing grouping, facets, and monitors based on `error.type` from breaking due to build-to-build name minification.
- `addError` calls without an explicit `errorType` now report a resolved type for common known exceptions instead of a platform-specific default (`UnknownError` on web, none on mobile), which may change how such errors are grouped.
- Fixed an issue where `DatadogTrackingHttpClient` could report a resource as stopped without ever having started it, which previously caused `DatadogClient` and `DatadogDioInterceptor` to skip tracking for certain requests.
- HTTP requests using methods not recognized by `RumHttpMethod` (such as `OPTIONS`) no longer cause a crash; they are now tracked as `GET` requests instead.
- Fixed RUM event parsing on Web, where missing fields in browser-captured events could previously cause parsing errors.

## 4.0.0-preview.1

### Breaking Changes

- Raises the minimum required versions to Dart 3.10 and Flutter 3.38; projects on older versions must upgrade before using this release.
- Configuring Datadog now requires a `service` name to be explicitly set; previously used fallback or guessed values (such as the executable name on Desktop) are no longer used.
- The `featureOperations` API has been renamed to `operations` to match the updated native SDK naming; update any code referencing `featureOperations`.
- The web platform now requires the v7 Browser SDK; update your `index.html` to load the v7 CDN scripts as described in the migration guide.

### Features

- Added macOS support, powered by `dd-sdk-ios` through shared Darwin platform code with iOS.
- Added Windows and Linux support through a new `datadog_flutter_plugin_desktop` package built on `dd-sdk-cpp`.
- Added support for specifying a custom data directory on Desktop platforms, along with a new `getSuggestedDesktopDataDirectory` helper for choosing an OS-appropriate default; a warning is now logged if the current working directory is used, since this is unsuitable for production apps.

## 3.7.0

### Features

- `DeterministicSampler` is now available, using Knuth hashing on session IDs to produce consistent sampling decisions across SDKs.

## 3.6.0

### Features

- Adds source-map symbolication support for WebAssembly-based Flutter web apps. Errors containing WebAssembly stack frames report `error.source_type: browser+wasm`. They also include `error.wasm_modules` metadata with `debug_info_type: sourcemap` for each unique `.wasm` module URL.
- Update to iOS SDK 3.16.0. For a complete list of changes, see the [iOS SDK CHANGELOG](https://github.com/DataDog/dd-sdk-ios/blob/HEAD/CHANGELOG.md).
  - Adds `disallowList` to `RUM.Configuration.URLSessionTracking` to exclude URLs from automatic RUM resource tracking, with `*` wildcard support.
  - Fixes an `EXC_BREAKPOINT` crash that could occur when a log or RUM attribute's `encode(to:)` throws after partially encoding a value.
- Update to Android SDK 3.13.1. For a complete list of changes, see the [Android SDK CHANGELOG](https://github.com/DataDog/dd-sdk-android/blob/HEAD/CHANGELOG.md).
  - Fixes a bug where `view` was no longer required in RUM events, restoring the correct requirement.
  - Adds widget support for `timeseries` in dashboard/graph configurations.
  - Fixes long task duration computation producing incorrect values.
  - Fixes a potential deadlock/ANR in `DatadogRumMonitor.handleEvent` during JVM crashes.
  - Prevents inactive views from overwriting `last_view_event`.
  - Fixes a `RuntimeException` that could occur in `SystemSettingsWrapper`.
  - Guards `featureContext.clear()` calls in `DatadogCore` to prevent crashes.
  - Always applies the configured app launch sample rate in the Profiling feature.
  - `DdTags` are now mixed into web view events for richer metadata.
  - Updates several hardcoded data limits to more permissive values.
  - Improves telemetry for reading errors on dropped events.

## 3.5.1

* [Web] Use JS types in TracingUrl closure. See [#1127](https://github.com/DataDog/dd-sdk-flutter/issues/1127)
* [Android] Prevent retaining a potentially GC'd Companion object. See [#1133](https://github.com/DataDog/dd-sdk-flutter/issues/1133)

## 3.5.0

* [Android] Prevent native crash when reading RUM context for tracing. See [#1106](https://github.com/DataDog/dd-sdk-flutter/issues/1106)
* [iOS] Attempt to avoid crashes caused by forced app termination. See [#1062](https://github.com/DataDog/dd-sdk-flutter/issues/1062)
* Prefer a widget's own tooltip over subtree content for action descriptions.
* Update Kotlin versions to 2.2.20.
* Recognize FloatingActionButton in `RumUserActionDetector`.
* Use Tooltip message as fallback action description in `RumUserActionDetector`.
* Add `trackWatchdogTerminations` to `DatadogRumConfiguration`.
* Upgrade iOS SDK to 3.15.0. For a full list of changes, see the [iOS Changelog](https://github.com/DataDog/dd-sdk-ios/blob/develop/CHANGELOG.md).
  * Bump KSCrash to 2.5.1.
  * Merge WebView RUM `ddtags` by key to avoid duplicate keys.
  * `onSessionStart` is now called only after sampling information used by WebView Tracking is in place, avoiding missing traces in early requests.
* Upgrade Android SDK to 3.12.1. For a full list of changes see the [Android Changelog](https://github.com/DataDog/dd-sdk-android/blob/develop/CHANGELOG.md).
  * Fix clock mismatch in `DefaultAppStartTimeProvider` app start time computation.
  * Fix R8 failures due to missing `SourceLines` annotation.

## 3.4.1

* Properly pin Android SDK version to 3.11.0.

## 3.4.0

* Parse route query string into view.url, which allows for searching for query parameters in Datadog with `@view.url_query.*`.
* Guard against apps using AGP 9 with `buildInKotlin` set to false.
* Update all gradle files to support AGP 9. See [#1059](https://github.com/DataDog/dd-sdk-flutter/issues/1059)
* Upgrade iOS SDK to 3.13.0. For a full list of changes, see the [iOS Changelog](https://github.com/DataDog/dd-sdk-ios/blob/develop/CHANGELOG.md).
  * Fix several instances where misaligned memory could be loaded without proper checking. 
* Upgrade Android SDK to 3.11.0. For a full list of changes see the [Android Changelog](https://github.com/DataDog/dd-sdk-android/blob/develop/CHANGELOG.md).
  * Report carrier info on Android API 24+.
  * Optimize `isMainProcess` detection.
  * Remove regex usage in `MemoryVitalReader`.
  * Enforce schema character set on `vital.name` in Operation APIs.
  * Write `CUSTOM` RUM actions immediately.
  * Move broadcast-receiver dispatch off the main thread to reduce ANRs.
  * Catch exception on the battery level query.
  * Atomically write NDK crash logs and catch `NumberFormatException`.
  * Catch `IllegalArgumentException` when reading trace input stream for last fatal ANR.

## 3.3.1

* Properly pin Android SDK version to 3.10.0.

## 3.3.0

* Capture HTTP request and response headers for RUM resources, including Flutter Web.
* Upgrade iOS SDK to 3.12.0. For a full list of changes, see the [iOS Changelog](https://github.com/DataDog/dd-sdk-ios/blob/develop/CHANGELOG.md).
  * Instrumented Web Views now have their tracing decision consistent with the native SDK.
  * Align public RUM session IDs with event formatting.
  * Prevent a crash from `VitalCPUReader` when the CPU tick counter rolls over.
  * Prevent crash misattribution when an inactive RUM view emits a terminal event after `stopResource()`.
* Upgrade Android SDK to 3.10.0. For a full list of changes see the [Android Changelog](https://github.com/DataDog/dd-sdk-android/blob/develop/CHANGELOG.md).
  * Use rebased `sessionReplaySampleRate` for deterministic Session Replay sampling.
  * Fix GraphQL errors extraction for streaming responses.
  * Move broadcast-receiver dispatch off the main thread to fix ANRs.

## 3.2.2

* Properly pin Android SDK to 3.8.0.

## 3.2.1

* Prevent stripping of iOS context methods. See [#990](https://github.com/DataDog/dd-sdk-flutter/issues/990)

## 3.2.0

* [Web] Add support for long custom actions (`startAction` / `stopAction`).
* [Web] Correctly correlate Actions with Resources, Errors, and Long Tasks
* Upgrade iOS SDK to 3.8.3. For a full list of changes, see the [iOS Changelog](https://github.com/DataDog/dd-sdk-ios/blob/develop/CHANGELOG.md).
  * Fix crash context C-string conversion in KSCrash injection.
* Upgrade Android SDK to 3.8.0. For a full list of changes see the [Android Changelog](https://github.com/DataDog/dd-sdk-android/blob/develop/CHANGELOG.md).
  * Support interstitial Activities case for TTID reporting.
  * Fix memory corruption in NDK module.
  * Propagate trace and session replay sample rates to RUM `ViewEvent`s.
  * Reduce .so file size.
  * Downgrade androidx-core to 1.15.0 in order to preserve Android compileSdk 35 compatibility.

## 3.1.3

* Properly pin Android SDK to 3.6.0.

## 3.1.2

* [iOS] Prevent stripping of iOS context methods. See [#990](https://github.com/DataDog/dd-sdk-flutter/issues/990).

## 3.1.1

* [iOS] Fix stripped C symbol for getting context. See [#979](https://github.com/DataDog/dd-sdk-flutter/issues/979).

## 3.1.0

* Improve precedence handling for nested `GestureDetector` and `InkWell`.
* Update iOS SDK to 3.7.0. For a full list of changes, see the [iOS Changelog](https://github.com/DataDog/dd-sdk-ios/blob/develop/CHANGELOG.md).
  * Report time to initial display (TTID).
  * Add public API to report time to full display (TTFD)
  * Remove application_start action from ApplicationLaunch.
  * Track Slow Frames (view hitches) by default.
  * Replace PLCrashReporter by KSCrash as `DatadogCrashReporting plugin.
  * Prevent crashes related to swapping the __cxa_throw function. 
  * Skip malformed Logs attributes individually instead of dropping the entire event, and log clear error messages.
  * Propagate feature flags to RUM error and view events for crashes, fatal app hangs, and watchdog terminations
* Update Android SDK to 3.6.0. For a full list of changes see the [Android Changelog](https://github.com/DataDog/dd-sdk-android/blob/develop/CHANGELOG.md).
  * Mark fatal ANR as processed before RUM events are written.

## 3.0.2

* Properly pin Android SDK version to 3.5.0.

## 3.0.1

* Add missing Proguard rules for Android. See [#932](https://github.com/DataDog/dd-sdk-flutter/issues/932)

## 3.0.0

* Switch to merged vital event mapper in Android.
* Set trace sampling rate to default to 100%.
* Support automatic `dart:io` network tracking from background isolates.
* Support getting context from background isolates.
* Support view attributes.
* Fix issue re-initializing platform channel platform.
* Add support for Feature Operations.
* [Web] Support additional web only configuration options. See [#866](https://github.com/DataDog/dd-sdk-flutter/issues/866)
* Support background isolate tracking. See [#869](https://github.com/DataDog/dd-sdk-flutter/issues/869) [#828](https://github.com/DataDog/dd-sdk-flutter/issues/828) [#580](https://github.com/DataDog/dd-sdk-flutter/issues/580)
* Support RUM context in trace headers.
* Support consistent sampling based on session ID.
* Support event mappers through JNI on Android.
* Update Kotlin version to 2.1.0.
* Support mandatory user and account info.
* [Web] Support `source`, `variant`, and `sdkVersion`.
* [Web] Use UUID for resource key over ID.
* Upgrade Android min versions for v3.
* Update plugin APIs to v3 to avoid compiler errors.
* Support manual resource tracking on web.
* Support deterministic sampling decisions on distributed traces.
* Change `TraceContextInjection` default to `sampled`.
* Update iOS SDK to 3.4.0. For a full list of changes, see the [iOS Changelog](https://github.com/DataDog/dd-sdk-ios/blob/develop/CHANGELOG.md).
  * Improve Memory vital collected using phys_footprint.
  * Align attribute propagation mechanism.
  * Stop reporting App hangs and Watchdog terminations for iOS widgets.
  * Align os and device attributes across all product features.
  * Remove fatal errors from Logs.
  * Introduce new category for network errors.
  * Add opt-out API to disable tracking memory warnings as RUM Errors.
  * Adds start and end Feature Operations APIs.
  * Sends accessibility attributes in View Updates.
  * Adds ddtags to RUM events.
  * Fixes `LogEvent` device types.
  * Adds missing `versionMajor` property.
  * Fix Logger race condition.
  * Fix typos in internal accessibility implementation.
  * Add `service` and `sdk_version` tags to log requests.
* Update Android SDK to 3.5.0. For a full list of changes, see the [Android Changelog](https://github.com/DataDog/dd-sdk-android/blob/develop/CHANGELOG.md).
  * RUM: Create view attributes update methods.
  * Core: Resolve batch file only during the actual write call.
  * Introduce event processing thread.
  * RUM: Update RUM feature context only after event processing completion.
  * RUM: Align attribute propagation mechanism.
  * Custom endpoint URL are taken as is
  * Logs: Don't send fatal errors to Logs, only send them to RUM.
  * Core: Monitor backpressure of context executor.
  * Core: Remove default value for the `addAccountExtraInfo` call.
  * Move session properties to `ddtags` over query parameters.
  * Bump minSdk version to 23.
  * RUM: Feature Operations public API.
  * Bump language and API versions to 1.8.
  * Move session properties to `ddtags` over query parameters.
  * Support sending anonymous user ids in logs.
  * Add internal `disableJankStats` config option.
  * Fix crash in `KronosTimeProvider`.
  * Handle potential `StackOverflowError`.
  * Add service name to `ddtags` of `LogEvent`.
  * Enable UI slow frames by default.
  * Fix service handling in `ddtags` of `LogEvent`.

## 2.16.1

* Pin `DictionaryCoder` to exact version 1.2.0 for iOS 12 compatibility.

## 2.16.0

* [Web] Add tracking consent support.

## 2.15.0

* [Web] Add extra user info support. See [#852](https://github.com/DataDog/dd-sdk-flutter/issues/852)

## 2.14.0

* [WEB] Fix `valueToJs` for WASM builds. See [#820](https://github.com/DataDog/dd-sdk-flutter/issues/820).
* Update iOS SDK to 2.30.1.
  * Add ddtags to RUM events.
* Update Android SDK to 2.25.1.
  * Add ddtags to RUM events.

## 2.13.2

* Fix compileSdk to be 35 on main package. See [#834](https://github.com/DataDog/dd-sdk-flutter/issues/834)

## 2.13.1

* Add back in import of meta package. See [#815](https://github.com/DataDog/dd-sdk-flutter/issues/815)

## 2.13.0

* Don't attempt to get size of `RenderBox`es that don't have size. See [#809](https://github.com/DataDog/dd-sdk-flutter/issues/809)
* Add `trackBackgroundEvents` to RUM. See [#795](https://github.com/DataDog/dd-sdk-flutter/issues/795)
* [WEB] Support user info in logs. See [#781](https://github.com/DataDog/dd-sdk-flutter/issues/781)
* [WEB] Fix conversion of Dart `List`s to `JSArray`s.

## 2.12.0

* Support spm in all packages. See [#776](https://github.com/DataDog/dd-sdk-flutter/issues/776)
* Restrict `json_serializable` package version.
* Add support for ap2 datacenter.
* Support basic capture of text fields.
* Support Flutter overhead for Session Replay.
* Fix random trace id generation on web. See [#744](https://github.com/DataDog/dd-sdk-flutter/issues/744)
* Update iOS SDK to 2.30.0. For a full list of changes, see the [iOS Changelog](https://github.com/DataDog/dd-sdk-ios/blob/develop/CHANGELOG.md#2300--28-07-2025).
  * Fix Fatal App Hang Duplicates.
  * Propagate RUM session ID in request headers.
  * Improve feature-to-feature communication performances.
  * Increase RUM batch maximum age to 24hrs.
  * Add support for AP2 Datacenter. You can configure it setting DatadogSite.ap2 on Datadog.Configuration.site.
  * Add Clear User Info API.
  * Collect battery and locale attributes.
* Update Android SDK to 2.25.0. For a full list of changes, see the [Android Changelog](https://github.com/DataDog/dd-sdk-android/blob/develop/CHANGELOG.md#2250--2025-07-28).
  * Remove the noisy warning log as for some views it is normal to not have ITV.
  * RUM: Fix background session start reason.
  * Catch exceptions during the Power or Battery broadcast intents processing.
  * Add public APIs for set account information.
  * Report resource with size 0.
  * Create a new RumViewScope when the session is renewed.
  * Add Clear User Info API. 

## 2.11.0

* Fix an issue where nested gesture detectors would always use the topmost. See [#738](https://github.com/DataDog/dd-sdk-flutter/issues/738)
* Add configuration option for anonymous user tracking.
* Upgrade gson to 2.12.1. See [#725](https://github.com/DataDog/dd-sdk-flutter/issues/725)
* Upgrade Android projects to AGP 8.6.0.
* Add custom "Interaction To Next View" metric for Flutter.
* Add "First Build Complete" vital attribute.
* Fix cast exception when reporting long task duration.
* Ignore warnings for stricter Dart analyzer.
* Support configuration of TNS.
* Use Flutter timestamps for RUM actions.
* Support `InAppWebView`. See [#624](https://github.com/DataDog/dd-sdk-flutter/issues/624)
* Allow `RumUserActionAnnotation` in subtrees.
* Update iOS SDK to 2.25.0. For a full list of changes, see the [iOS Changelog](https://github.com/DataDog/dd-sdk-ios/blob/develop/CHANGELOG.md#2250--03-04-2025).
  * Fix sporadic file overwrite during consent change, ensuring event data integrity.
  * Fix memory leak in Session Replay where privacy overrides retained UIViews.
  * Add `addAttributes` and `removeAttributes` APIs.
  * Adds anonymous identifier configuration for RUM Sessions linking.
  * Fix view drop in SwiftUI modal navigation.
  * Calculate Hang rate and Hitch rate in RUM.
* Update Android SDK to 2.20.0. For a full list of changes, see the [Android Changelog](https://github.com/DataDog/dd-sdk-android/blob/develop/CHANGELOG.md#2200--2025-04-07).
  * Don't warn about missing views on `PerformanceMetric` events.  
  * Add warning log when initializing the SDK outside of the main process.
  * Implement the basic logic for `time-to-network-settle` view metric.
  * Implement the basic logic for `interaction-to-next-view-metric`.
  * Fix `_dd.rule_psr` attribute calculation for RUM.
  * Improve `updateFeatureContext` performances.
  * RUM: Avoid logging initial `null` `viewLoadingTime` on first call to `addViewLoadingTime`.
  * Support Flutter's FBC and custom INV values.
  * Add missing builder function for anonymous user tracking.

## 2.10.2

* Add missing `AP1` support to Flutter Web.

## 2.10.1

* Fix iOS compilation for Flutter 3.29

## 2.10.0

* Support for `datadog_inappwebview_tracking`. See [#624](https://github.com/DataDog/dd-sdk-flutter/issues/624).
* Update Android SDK to 2.16.0. For a full list of changes, see the [Android Changelog](https://github.com/DataDog/dd-sdk-android/blob/develop/CHANGELOG.md#2160--2024-11-20).
  * Add warning log when initializing the SDK outside the main process.
  * Update Gradle to version 8.10.2.

## 2.9.0

* Add ability to add custom gesture detectors to `RumUserActionDetector`.
* Add ability to add custom attributes to `RumUserActionAnnotation`.
* Extract route names from any base `Route`.
* Fix distributed tracing for Web.
* Fix WebView tracking on Android.
* Update iOS SDK to 2.20.0. For a full list of changes, see the [iOS Changelog](https://github.com/DataDog/dd-sdk-ios/blob/develop/CHANGELOG.md#2200--14-11-2024).
  * Fix race condition during consent change, preventing loss of events recorded on the current thread.
* Update Android SDK to 2.15.1. For a full list of changes, see the [Android Changelog](https://github.com/DataDog/dd-sdk-android/blob/develop/CHANGELOG.md#2151--2024-11-04).
  * Use Java 11 bytecode for public modules.
  * Fix the regression for the `TelemetryErrorEvent` with throwable.

## 2.8.0

* Add `DialogRoute` handling to the `defaultViewInfoExtractor`.
* Add experimental `addViewLoadingTime` API to RUM.
* Increase timeout for mappers on Android. See [#652]
* Fix an issue where incorrect method channels were called for mappers in cases where multiple channels exist on Android. See [#652]
* Update iOS SDK to 2.18.0. For a full list of changes, see the [iOS Changelog](https://github.com/DataDog/dd-sdk-ios/blob/develop/CHANGELOG.md#2180--25-09-2024).
  * Ignore network reachability on watchOS.
  * Send retry information with network requests.
* Update Android SDK to 2.14.0. For a full list of changes, see the [Android Changelog](https://github.com/DataDog/dd-sdk-android/blob/develop/CHANGELOG.md#2140--2024-09-25).
  * Use NO_EXPORT_FLAG for BroadcastReceiver on API above 26.
  * Update OkHttp to 4.12.0.
  * Update Gradle to 8.9 and AGP to 8.5.2.
  * Make sure user properties are immutable when setUserInfo.

## 2.7.0

* Support selective injection of trace contexts with TraceContextInjection configuration item.
* Bump minimum Dart version to 3.3.0 (Flutter 3.19.0).
* Add WASM support by removing references to `dart:html` and `package:js`
* Wait to start views on Flutter Web to avoid location mismatch.
* Upgrade Android to `compileSdkVersion` 34 to prevent issues with Flutter 3.24. See [#639].
* Add an option to support detection of non-fatal ANRs on Android.
* Add an option for detecting non-fatal app hangs within a givin threshold on iOS.
* Update iOS SDK to 2.15.0. For a full list of changes, see the [iOS Changelog](https://github.com/DataDog/dd-sdk-ios/blob/develop/CHANGELOG.md#2150--25-07-2024)
  * Send memory warnings as RUM errors
  * Inject backtrace reporter into Logs feature.
  * Use `#fileID` over `#filePath` as the default argument in errors.
* Update Android SDK to 2.12.1
  * InternalMetrics: Add sampling rate to internal metrics.
  * Core: Increase retry delay on DNS error.
  * Reduce Method Call Sample Rate and limit total telemetry events sent per session

## 2.6.0

* Remove use of singletons for RUM / Logs plugins to fix "No Implementation Found" errors. See [#596]
* Upgrade iOS SDK to 2.13.0. For a full list of changes, see the [iOS Changelog](https://github.com/DataDog/dd-sdk-ios/blob/develop/CHANGELOG.md#2130--13-06-2024)
  * Bump IPHONEOS_DEPLOYMENT_TARGET and TVOS_DEPLOYMENT_TARGET from 11 to 12.
  * Fix compilation issues on Xcode 16 beta.
  * Crash errors now include up-to-date global RUM attributes.
* Update Android SDK to 2.11.0. For a full list of changes, see the [Android Changelog](https://github.com/DataDog/dd-sdk-android/blob/develop/CHANGELOG.md#2110--2024-06-20)
  * Global: Fix thread safety warnings
  * Limit total telemetry events sent per session.
  * Add Method Call Telemetry.
  * RUM: Flag critical events in custom persistence.
  
## 2.5.0

* Support 128-bit trace ids in distributed tracing.
* Update iOS to 2.11.0. For a full list of changes, see the [iOS changelog](https://github.com/DataDog/dd-sdk-ios/blob/develop/CHANGELOG.md#2110--08-05-2024).
  * Add fatal app hang tracking in RUM.
  * Solve false-positive privacy manifest warnings on Required Reason API usage.
  * Call RUM's `errorEventMapper` for crashes.
  * Support calling log event mapper for crashes.
  * Start sending data immediately after SDK is initialized.
* Update Android to 2.9.0. For a full list of changes see the [Android Changelog](https://github.com/DataDog/dd-sdk-android/blob/develop/CHANGELOG.md#290--2024-05-02)
  * Call RUM's `errorEventMapper` for crashes.
  * Start sending batches immediately after feature is initialized.

## 2.4.0

* Add `error.source_type` to logs when a stack trace is provided.
* Fix default console print functions. See [#575] and [#574]
* Loosen the restriction on the `js` package to allow `<0.8`. See [#572]
* Add support for global attributes for logs.
* Passing `null` to `addAttribute` now calls `removeAttribute` instead of silently failing.
* Add support for custom error fingerprints with `DatadogAttributes.errorFingerprint`.
* Upgrade iOS SDK to 2.8.1. For a full list of changes, see the [iOS Changelog](https://github.com/DataDog/dd-sdk-ios/blob/develop/CHANGELOG.md#280--19-03-2024)
  * Add global log attributes
  * Add Device's Brand, Name, and Model in LogEvent.
  * Add source_type when sent from cross platform logs.
  * Allow setting custom fingerprints on errors
* Update Android SDK to 2.7.0. For a full list of changes, see the [Android Changelog](https://github.com/DataDog/dd-sdk-android/blob/develop/CHANGELOG.md#270--2024-03-21)
  * Add source_type when sent from cross platform logs.
  * Add support for global attributes on logs.
  * Allow setting custom fingerprints on errors.
  * Set source_type on native crashes to ndk.
  * Do not update RUM View global properties after the view is stopped.
  * Make a copy of attributes before passing them to RUM event.
  * RUM\Logs: Report all threads in case of crash.
  * Fix crash in frame rate vital detection.

## 2.3.0

* Add `batchProcessingLevel` configuration option.
* Add `clearAllData` method.
* Fix `firstPartyHosts` not working for Flutter Web. See [#554]
* Fix an issue where initializing the Datadog SDK from multiple engines would crash on iOS. This does not provide multiple engine support.
* Fix an issue where Trace Id generation would throw a range error on Flutter web. See [#558]
* Update iOS SDK to 2.7.1. For a full list of changes, see the [iOS Changelog](https://github.com/DataDog/dd-sdk-ios/blob/develop/CHANGELOG.md#270--25-01-2024)
  * Fix `view.time_spent` in RUM view events
  * Add privacy manifest to `DatadogCore`
  * Link crashes sent as Log events to RUM session
* Update Android SDK to 2.5.1. For a full list of changes, see the [Android Changelog](https://github.com/DataDog/dd-sdk-android/blob/develop/CHANGELOG.md#251--2024-01-24)
  * Prevent a crash due to concurrent modification of custom attributes.


## 2.2.0

* Add an accessor for current session Id.
* Fix OTel trace and span ids to be lower hex. See [#543]
* Update iOS SDK to 2.6.0. For a full list of changes, see the [iOS Changelog](https://github.com/DataDog/dd-sdk-ios/blob/develop/CHANGELOG.md#260--09-01-2024)
* Update the Android SDK to 2.5.0. For a full list of changes, see the [Android Changelog](https://github.com/DataDog/dd-sdk-android/blob/develop/CHANGELOG.md#250--2024-01-15)
  * RUM: Better handling of event write errors in RUM. 
  * RUM: Safe serialization of user-provided attributes.
  * RUM: Add additional status codes as retryable.

## 2.1.1

* Update iOS SDK to 2.5.1. For a full list of changes, see the [iOS Changelog](https://github.com/DataDog/dd-sdk-ios/blob/develop/CHANGELOG.md#251--20-12-2023)
  * Fix `view.time_spent` being not reported correctly in RUM views.

## 2.1.0

* `DatadogLogger` will no longer leak its reference to its native Logger.
* Fix debug output from native `DatadogSdk` on iOS.
* Fix `LogLevel` being private. See [#518]
* Make `DatadogRumPlugin` a singleton on Android to avoid losing its connection to the `RUMMonitor` during backgrounding.
* Update iOS SDK to 2.5.0. For a full list of changes, see the [iOS Changelog](https://github.com/DataDog/dd-sdk-ios/blob/develop/CHANGELOG.md#250--08-11-2023)
* Update Android SDK to 2.3.0. For a full list of changes, see the [Android Changelog](https://github.com/DataDog/dd-sdk-android/blob/develop/CHANGELOG.md#230--2023-11-21)
  * Make NDK stack traces more standard.
  * Make sure we use try-locks in our NDK signal catcher.

## 2.0.0

Release 2.0 introduces breaking changes. Follow the [Migration Guide](MIGRATING.md) to upgrade from 1.x

* Update to v2.0 of Datadog SDKs.
* Update UUID to ^4.0. See [#472]
* Change default tracing headers for first party hosts to use both Datadog headers and W3C tracecontext headers.
* Fix automatic resource tracking for Flutter Web

## 1.6.0

* Fix an issue where failing to load Datadog modules on Web threw an error (and potentially broke application loading).
* Add the ability to specify a sampling rate for loggers.
* Add a "NoOp" platform, usable when performing headless Flutter widget tests.
* Update iOS SDK to 1.23.0
  * RUM payloads are now optimised by including less view updates
  * Prevent attributes from propagating from Errors and LongTasks to Views
* Added support for Gradle 8 from @wrbl606. See [#462]

## 1.5.1

* Update Android SDK to 1.19.2
  * Ignore adding custom timings and feature flags for the stopped view.

## 1.5.0

* Use `PlatformDispatcher.onError` over `runZonedGuarded` for automatic error tracking and to avoid a Zone mismatch exception in Flutter 3.10. See [#416]
* Increase minimum Flutter version to 3.3, Dart 2.18, fully support Futter 3.10 / Dart 3
* Another attempt to fix the crash on exit on iOS. See [#414]
* Fix an issue where calls into Datadog would not provide accurate stack traces.

## 1.4.0

* Add the ability to stop a RUM session. A new session is started on the next user interaction or on the next view start. See [#147]
* Increase minimum Flutter version to 3.0, Dart 2.17. See [#386]
* Update Android SDK to 1.19.0. For a full list of changes see [https://github.com/DataDog/dd-sdk-android/releases/tag/1.19.0]
* Update iOS SDK to 1.19.0. For a full list of changes see [https://github.com/DataDog/dd-sdk-ios/releases/tag/1.19.0]

## 1.3.3

* Fix a crash on exit on iOS. See [#390]

## 1.3.2

* Add Web View tracking through the `webview_flutter` package.
* Bind `consolePrint` callback earlier in iOS to make sure initialization errors can be seen in the console. See [#328]
* Fix `version` not properly populating on Flutter Web. See [#334]
* Improve `RumUserActionDetector` to detect more widgets, including `BottomNavigationBar`, `Tab`, `Switch`, and `Radio`
* Remove an extra call to `FlutterError.presentError` made in `runApp`.  See [#358]
* Set `sessionReplaySampleRate` to 0 during initialization for Browser as Session Replay is not supported.
* Support `errorType` on `DdRum.addError` and `DdRum.addErrorInfo`. See [#372]

## 1.2.3

* Fix b3 and tracecontext using incorrect Trace and Span ids during request tracking.

## 1.2.2

* Potentially fix a crash on exit on iOS. See [#341]

## 1.2.1

* Remove reference to a gradle file that was not included in `pub deploy`

## 1.2.0

* 🔥 BREAKING - Log functions (`debug`, `info`, `warn`) now use `attributes` as a named argument instead of a positional argument.
* Allow errors to be sent on all log functions. See [#264][]
* Disable tracing by default in iOS. Silences a benign warning from the SDK. See [#280][]
* Add ability to modify logs before send with `logEventMapper`
* Allow setting sdkVerbosity prior to calling `DatadogSdk.runApp`
* Update Android SDK to 1.16.0
  * Logs: Make a local copy of tags before creating `LogEvent`.
  * RUM: Synchronize access to `DatadogRumMonitor#rootScope` when processing fatal error.
  * Logs: Add `device.architecture` to logs.
  * Logs: Add a logger method to log error information from strings.
  * RUM: Add frustration signal 'Error Tap'.
  * RUM: Report frustration count on views.
  * RUM: Create internal API for sending technical performance metrics.
* Update iOS SDK to 1.14.0
  * Add a method for sending error attributes on logs as strings
  * Add a method to add user info properties.

## 1.1.0

* Add methods for attaching to existing instances of the DatadogSdk for "add-to-app" scenarios.
* Add `addUserExtraInfo` method for providing extra user attributes without overwriting other user info. See [#254][]
* Add `RumConfiguration.vitalUpdateFrequency` to allow control over how often the Native SDKs query for vitals (CPU and memory usage).
* Fix a crash caused by attempting to send logs while an app was terminating See [#271][]

## 1.0.1

* Update Android SDK to 1.14.1
  * Add CPU architecture to the collected device information.

## 1.0.0

* Deprecation - `DdSdkConfiguration.customEndpoint` has been deprecated in favor of `DdSdkConfiguration.customLogsEndpoint` and `RumConfiguration.customEndpoint`.
* Added `DdSdkConfiguration.version` configuration option for specifying a custom application version.
* Fix `null` values in attributes not being correctly encoded on iOS.
* Add `flavor` as a configuration parameter.
* Updated iOS SDK to 1.12.0
* Updated Android SDK to 1.14.0

## 1.0.0-rc.3

* 🔥 MAJOR - Fixed an issue on Android where Datadog would not properly reinitialize after backing out of an application (pressing the back button on the home screen) and returning to it.
* Fix Flutter 3 log spam regarding use of `?.` on WidgetBindings.instance. See [#203][]
* Sync long task threshold between Flutter and Native long task reporting.
* Fix an issue where events that contained lists from `dart:typed_data` (`Float32List`, `Uint8List`, etc) were not being encoded / sent on iOS.
* Update iOS SDK to 1.12.0-beta3

## 1.0.0-rc.2

* Fix an issue with using `WidgetBindings.instance` as a non-optional (Property is optional pre-Flutter 3.0)

## 1.0.0-rc.1

* Update Android SDK to 1.14.0-beta1
* Update iOS SDK to 1.12.0-beta2
  * Include the exact model information in RUM `device.model`. Also fixes [#133][]
* Remove deprecated tracing feature.
* Removed `RumHttpMethod.unknown` as it is translated GET on the native side anyway.
* Added Long Task reporting.

## 1.0.0-beta.3

* Update Android SDK to 1.13.0-rc1
  * Improve local LogCat messages from the SDK.
  * Disables vitals collection when app is in the background.
  * Fix updating Global RUM context when a view is stopped.
  * For a full list of changes see the [Android Changelog](https://github.com/DataDog/dd-sdk-android/blob/develop/CHANGELOG.md#1130--2022-05-24).
* Update iOS SDK to 1.11.0
  * For a full list of changes see the [iOS Changelog](https://github.com/DataDog/dd-sdk-ios/blob/develop/CHANGELOG.md#1110--13-06-2022)
* Made analysis rules stricter and switched several attribute map parameters from `Map<String, dynamic>` to `Map<String, Object?>` for better compatibility with `implicit-dynamic: false` See [#143][] and [#148][]
* Fix `serviceName` configuration parameter [#159][]

## 1.0.0-beta.2

* Update iOS SDK to 1.11-rc1
  * Allow manually tracked resources in RUM Sessions to detect first party hosts.
  * Better error message when encountering an invalid token (Fixes #117).
  * Fix RUM events to support configured `source` property.
  * For a full list of changes, see the [iOS Changelog](https://github.com/DataDog/dd-sdk-ios/blob/develop/CHANGELOG.md#1110-rc1--18-05-2022).
* Added `datadogReportingThreshold` to `LoggingConfiguration` to support only sending logs above a certain threshold to Datadog.
* Add support for setting a tracing sample rate for RUM.
* Expose `DdLogs` through the main package import. Added documentation to DdLogs.
* Added initial Flutter Web features and tests. Note: Flutter Web is not ready for production use.

## 1.0.0-beta.1

* Update iOS SDK to 1.11-beta2
  * Stop reporting pre-warmed application launch time.
  * Reduce the number of intermediate view events sent in RUM payloads.
  * For a full list of changes, see the [iOS Changelog](https://github.com/DataDog/dd-sdk-ios/blob/develop/CHANGELOG.md#1110-beta1--04-26-2022).
* Send `firstPartyHosts` to Native SDKs during initialization. Make
  `firstPartyHosts` property on read only `DatadogSdk` read only. 
* 💥 Breaking! - Deprecated non-RUM resource tracing.
* Properly report `source` as Flutter on iOS.

## 1.0.0-alpha.2

* Cancel spans on DatadogTrackingHttpClient when RUM is enabled (prevent spans
  from leaking native resources)
* Remove native view tracking (Activities and Fragments) from Android by default
* Add support for creating multiple named loggers: `DatadogSdk.createLogger` and
  `LoggingConfiguration.loggerName`
* Add support for configuring whether loggers send data to Datadog:
  `LoggingConfiguration.sendLogsToDatadog`
* 💥 Breaking! - Removed `DdSdkConfiguration.trackHttpClient`. This has been
  replaced with a standalone `datadog_tracking_http_client` package.
* 💥 Breaking! - `DdSdkConfiguration.site` is now a required parameter and no
  longer defaults to `DatadogSite.us1`

## 1.0.0-alpha.1

* Support for Logging, Tracing (including Datadog Distributed Tracing) and RUM
  * iOS Support with Datadog SDK for iOS 1.9.0
  * Android Support with Datadog SDK for Android 1.12.0-alpha2
* Automatically track network requests with `DatadogTrackingHttpClient`
* Error reporting for iOS, Android, and Android NDK crashes.

[#133]: https://github.com/DataDog/dd-sdk-flutter/issues/133
[#143]: https://github.com/DataDog/dd-sdk-flutter/issues/143
[#147]: https://github.com/DataDog/dd-sdk-flutter/issues/147
[#148]: https://github.com/DataDog/dd-sdk-flutter/issues/148
[#159]: https://github.com/DataDog/dd-sdk-flutter/issues/159
[#175]: https://github.com/DataDog/dd-sdk-flutter/issues/175
[#203]: https://github.com/DataDog/dd-sdk-flutter/issues/203
[#254]: https://github.com/DataDog/dd-sdk-flutter/issues/254
[#264]: https://github.com/DataDog/dd-sdk-flutter/issues/264
[#271]: https://github.com/DataDog/dd-sdk-flutter/issues/271
[#280]: https://github.com/DataDog/dd-sdk-flutter/issues/280
[#297]: https://github.com/DataDog/dd-sdk-flutter/issues/297
[#305]: https://github.com/DataDog/dd-sdk-flutter/issues/305
[#328]: https://github.com/DataDog/dd-sdk-flutter/issues/328
[#334]: https://github.com/DataDog/dd-sdk-flutter/issues/334
[#358]: https://github.com/DataDog/dd-sdk-flutter/issues/358
[#372]: https://github.com/DataDog/dd-sdk-flutter/issues/372
[#390]: https://github.com/DataDog/dd-sdk-flutter/issues/390
[#414]: https://github.com/DataDog/dd-sdk-flutter/issues/414
[#416]: https://github.com/DataDog/dd-sdk-flutter/issues/416
[#462]: https://github.com/DataDog/dd-sdk-flutter/issues/462
[#472]: https://github.com/DataDog/dd-sdk-flutter/issues/472
[#518]: https://github.com/DataDog/dd-sdk-flutter/issues/518
[#543]: https://github.com/DataDog/dd-sdk-flutter/pull/543
[#554]: https://github.com/DataDog/dd-sdk-flutter/pull/554
[#558]: https://github.com/DataDog/dd-sdk-flutter/issues/558
[#572]: https://github.com/DataDog/dd-sdk-flutter/issues/572
[#574]: https://github.com/DataDog/dd-sdk-flutter/issues/574
[#575]: https://github.com/DataDog/dd-sdk-flutter/issues/575
[#596]: https://github.com/DataDog/dd-sdk-flutter/issues/596
[#639]: https://github.com/DataDog/dd-sdk-flutter/issues/639
[#652]: https://github.com/DataDog/dd-sdk-flutter/issues/652
