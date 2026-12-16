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

Native tests for the Android and iOS bridges live with their sources in `android/` and `ios/`.
