# Contributing to datadog_profiling

See the repository [CONTRIBUTING.md](../../CONTRIBUTING.md) for general guidelines.

## Running tests

From this directory:

```bash
flutter test
flutter test --platform chrome
```

After changing `DatadogProfilingConfiguration`, regenerate the serialization code:

```bash
dart run build_runner build --delete-conflicting-outputs
```

## Native tests

The Android bridge has unit tests in `android/src/test`. Run them from the example app:

```bash
cd example/android
JAVA_HOME=<JDK 17 or 21> ./gradlew :datadog_profiling:testDebugUnitTest
```

The iOS bridge has no unit tests yet.
