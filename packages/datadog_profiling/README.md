# Datadog Flutter Profiling

Continuous profiling for Flutter apps on Android and iOS, using the Datadog native profilers.

## Requirements

- `datadog_flutter_plugin` with RUM enabled.
- Android: API 35 (Android 15) or later. On older versions enabling profiling does nothing.
- iOS: iOS 15 or later.

Other platforms ignore profiling.

## Setup

Add the package to your `pubspec.yaml`:

```yaml
dependencies:
  datadog_profiling: ^1.0.0-preview.1
```

Enable profiling in your Datadog configuration:

```dart
import 'package:datadog_flutter_plugin/datadog_flutter_plugin.dart';
import 'package:datadog_profiling/datadog_profiling.dart';

final configuration = DatadogConfiguration(
  clientToken: '<CLIENT_TOKEN>',
  env: '<ENV>',
  site: DatadogSite.us1,
  service: '<SERVICE>',
  rumConfiguration: DatadogRumConfiguration(applicationId: '<RUM_APPLICATION_ID>'),
)..enableProfiling(
    const DatadogProfilingConfiguration(
      continuousSampleRate: 100,
      applicationLaunchSampleRate: 100,
    ),
  );

await DatadogSdk.instance.initialize(configuration, TrackingConsent.granted);
```

Sample rates are percentages between 0 and 100. Omitted values use the native default.
Application launch profiling starts from the next launch of the app.

## License

Apache License, v2.0. See `LICENSE`.
