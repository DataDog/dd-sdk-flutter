# Changelog

## 3.4.0-preview.1

### Breaking Changes

- The minimum supported Dart and Flutter versions are now Dart 3.10 and Flutter 3.38; projects using older versions will need to upgrade before updating `datadog_webview_tracking`.
- CocoaPods is no longer supported on iOS; projects must build using Swift Package Manager (`--enable-swift-package-manager`) instead.

### Features

- WebView content tracked with `DatadogWebviewTracking` is now captured as part of Flutter Session Replay on both iOS and Android, so the WebView's area is no longer blank in replays of Flutter-only apps.

### Fixes

- On Android, the WebView tracking plugin now aligns its native `dd-sdk-android` dependency version with the core Datadog SDK plugin, preventing runtime `NoSuchMethodError` crashes caused by version mismatches when used alongside the core plugin.

## 3.3.0

**Note**: This release is a minor version bump even though it contains breaking changes, because the only breaking changes are new minimum required versions. The dependency on the Datadog Flutter Plugin v4 previews and the Dart version solver prevent an accidental upgrade to this version.

### Breaking Changes

- The minimum supported versions are now Dart 3.10 and Flutter 3.38; upgrade your SDK before updating to this version.
- The minimum supported iOS deployment target is now iOS 15.

## 3.2.0

### Features

- The `datadog_flutter_plugin` version constraint has been loosened to allow both v3 and v4 of the plugin.

### Fixes

- The Android build scripts now support Android Gradle Plugin 9 and require Kotlin 2.2.20+, resolving build failures seen with the latest Flutter betas.

## 3.1.0

* Support new versions of webview_flutter and Flutter 3.44. See [#950](https://github.com/DataDog/dd-sdk-flutter/issues/950)

## 3.0.3

* Loosen constraints on `webview_flutter_android`. See [#999](https://github.com/DataDog/dd-sdk-flutter/issues/999)

## 3.0.2

* Fix crash with iOS Webview tracking in Flutter 3.38+.

## 3.0.1

* Properly depend on Datadog 3.0.0.

## 3.0.0

* Update Kotlin version to 2.1.0.
* [Android] Fix `compileSdk` to be 35 on main package.
* Upgrade Android min versions for v3.

## 2.4.0

* Support spm in all packages. See [#776](https://github.com/DataDog/dd-sdk-flutter/issues/776)

## 2.2.0

* Fix use of webview_flutter in iOS due to API change.

## 2.1.0

* Update constraints on compatible versions of `datadog-sdk-android-webview`.

## 2.0.3

* Constrain to compatible versions of `datadog_flutter_plugin`

## 2.0.2

* Re-restrict `datadog_webview_plugin` version.

## 2.0.1

* Loosen restrictions on native SDK versions to allow `datadog_flutter_plugin` to dictate them.

## 2.0.0

* Update to v2.0 of Datadog SDKs

## 1.1.0

* Add support for Gradle 8

## 1.0.0

* Initial release
