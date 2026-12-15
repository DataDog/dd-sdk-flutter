## 2.2.0-preview.1

### Breaking Changes

- The minimum supported Dart and Flutter versions are now Dart 3.10 and Flutter 3.38; projects using older SDKs must upgrade before using this version.
- Cocoapods is no longer supported for iOS integration; apps must build using Swift Package Manager (`--enable-swift-package-manager`) instead.
- Configuring Datadog now requires a `service` name to be explicitly set; the SDK no longer guesses a default service value.

### Fixes

- On Android, the plugin's native SDK dependency now aligns with the core Datadog plugin's version, preventing `NoSuchMethodError` crashes that could occur at runtime when the versions mismatched.
- Updates the `flutter_inappwebview` dependency to a newer beta release, fixing compatibility issues with recent Android Gradle Plugin / Gradle versions.

## 2.1.0

### Features

- The version constraint on `datadog_flutter_plugin` has been loosened to allow v4, so `datadog_inappwebview_tracking` can now be used alongside either v3 or v4 of the core plugin.

## 2.0.0

* Update Kotlin version to 2.1.0.
* Add a Dio package.
* Upgrade Android min versions for v3.

## 1.2.0

* Revert changes specific to flutter_inappwebview 6.2 beta.
* Support spm in all packages. See [#776](https://github.com/DataDog/dd-sdk-flutter/issues/776)
* Specify android SDK version in datadog_inappwebview_tracking.

## 1.1.0-beta.1

* Update flutter_inappwebview support to 6.2.0-beta.2

## 1.0.1

* Loosen the version constraint in `inappwebiview_tracking`.

## 1.0.0

* Initial version
