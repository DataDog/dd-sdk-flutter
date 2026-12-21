# Flutter benchmark app

Measures how much CPU, memory and frame time the Datadog Flutter SDK costs,
starting with Session Replay. It runs in [Mobile App Testing](https://docs.datadoghq.com/synthetics/mobile_app_testing/)
the same way as the iOS (`dd-sdk-ios/BenchmarkTests`) and Android
(`dd-sdk-android/sample/benchmark`) benchmark runners.

The app is a widget catalog: Controls and Views screens, plus a
**Composition Tree** section whose pages use Flutter compositing effects
(opacity, blur, color filters, clips, shadows, masks, blend modes, nesting,
animations). Everything except one network image (Images screen) is bundled,
so every run draws the same thing. Photos come from
[Wonderous](https://github.com/gskinnerTeam/flutter-wonderous-app) (MIT, see
[WONDEROUS_LICENSE](WONDEROUS_LICENSE)).

## How it works

Synthetics can't reliably find Flutter widgets (Flutter draws everything in
one native view), so **the app drives itself**. Synthetics only launches it
with a scenario and a run, then waits.

1. The host reads the launch arguments (iOS: environment variables, Android:
   intent extras) and passes them to Dart over a method channel.
2. Native code samples CPU and memory on a background thread and uploads them
   to the Datadog metrics API every 10 seconds.
3. Dart sets up the SDK for the run and plays a scripted tour of the catalog
   (`lib/benchmark/tour/catalog_tour.dart`). The tour repeats until the app is
   stopped. It sends Flutter frame timings with the vitals.

The tour sends pointer events through `GestureBinding.handlePointerEvent`
(`lib/benchmark/tour/input_driver.dart`), so they are hit-tested like real
touches. Scroll physics, RUM action tracking and Session Replay touch recording
all see them. The pauses are fixed, so both runs do the same work at the same
time.

One lap opens every catalog item in menu order, then goes back to the menu.
It takes about 2 minutes. Drags are sized from the list's scroll
position: the tour scrolls to reach what it taps, or reads a screen to its end.

* menu: skim to the end and back to the top
* buttons & chips: tap buttons, toggle filter and choice chips, tap the FAB
* inputs: toggle switches and checkboxes, pick a radio, drag sliders, pick
  segments, type a name
* text: read to the end
* images: look at the photos for a few seconds, then read to the end
* lists & cards: browse the horizontal list to its end and back, toggle a
  switch tile, read to the end
* navigation: tap tabs and bar destinations, swipe to the last photo page
* composition tree pages: read to the end
* animated: pause and resume, add and remove a layer

When a step can't find what it should tap, the tour counts a failure
(`flutter.benchmark.tour.failures`) and goes back to the menu.

## Runs and scenarios

| Run            | SDK setup                                                          |
| -------------- | ------------------------------------------------------------------ |
| `baseline`     | RUM, with `RumUserActionDetector` and the navigation observer       |
| `instrumented` | the same, plus Session Replay (`SessionReplayCapture`)              |

Comparing `instrumented` with `baseline` isolates Session Replay.

| Scenario                    | Session Replay setup in `instrumented`                              |
| --------------------------- | ------------------------------------------------------------------- |
| `sessionReplay`             | SDK defaults: text, inputs and images masked, touches hidden        |
| `sessionReplayUnmasked`     | `maskSensitiveInputs`, images `maskNone`, touches shown             |
| `sessionReplayHighFidelity` | like `sessionReplayUnmasked`, with `TextCaptureMode.highFidelity`   |
| `sessionReplayCompositionTree` | like `sessionReplayUnmasked`, with the composition tree pipeline* |

\* The Flutter SDK doesn't expose the pipeline yet, so this currently records
like `sessionReplayUnmasked` (`TODO(composition-tree)` in
`lib/benchmark/benchmark_config.dart`).

Without a scenario, the app shows the catalog with no SDK and no tour.

## Metrics

All metrics are gauges tagged with `scenario`, `run`, `platform`,
`device_model`, `os_version`, `build`, `sdk_version`, `env` and
`flutter_mode`.

| Metric                                      | What                                                                    |
| ------------------------------------------- | ----------------------------------------------------------------------- |
| `flutter.benchmark.cpu`                     | App CPU over the interval, in % of one core (100 = one core busy)        |
| `flutter.benchmark.cpu.main`                | Platform thread, which also runs the Dart UI isolate (Flutter ≥ 3.29)    |
| `flutter.benchmark.cpu.ui`                  | Dart UI thread, when it is not merged with the platform thread           |
| `flutter.benchmark.cpu.raster`              | Flutter raster thread                                                    |
| `flutter.benchmark.cpu.dart`                | Dart worker threads: background isolates (the SR processor), GC          |
| `flutter.benchmark.cpu.other`               | Everything else: native SDK threads, I/O, threads that ended             |
| `flutter.benchmark.memory`                  | Highest memory of the interval, in bytes (iOS `phys_footprint`, Android `VmRSS`) |
| `flutter.benchmark.frame.build.p50/p90/p99/max`  | Frame build time on the UI thread, in ms                           |
| `flutter.benchmark.frame.raster.p50/p90/p99/max` | Frame raster time, in ms                                           |
| `flutter.benchmark.frame.jank`              | % of frames over the display's frame budget                              |
| `flutter.benchmark.frame.rate`              | Frames Flutter produced per second                                       |
| `flutter.benchmark.tour.laps` / `.failures` | Tour progress. Check that both runs did the same work                    |

Native frame counters (CADisplayLink, Choreographer) follow the display, not
the frames Flutter renders, so frame data comes from Flutter's `FrameTiming`.

## Credentials

Copy `dd.env.example` to `dd.env` (git-ignored) and fill it in. The app
bundles it as an asset and reads it at startup, like the other apps in this
repo:

* `DD_CLIENT_TOKEN`, `DD_APPLICATION_ID`: where the SDK under test sends RUM
  and replays.
* `DD_API_KEY`: used to submit the benchmark metrics. Without it, vitals are
  only logged (`[Benchmark] cpu=…` in the device logs).
* `DD_SITE` (a `DatadogSite` name, default `us1`) and `DD_ENV` (default
  `benchmarks`).

`dd.env` must exist to build. `melos prepare` (`melos generate_env`) writes it
from the `DD_CLIENT_TOKEN` and `DD_APPLICATION_ID` environment variables, like
for the other apps, and overwrites it: add `DD_API_KEY` again after running it.
The build script passes the build ID (`BENCHMARK_BUILD_ID`) with
`--dart-define`, since it changes with every build.

Without SDK credentials, the SDK still runs with a placeholder token, but its
uploads are rejected.

## Running locally

Measure on a real device in release (or profile) mode. Debug builds run Dart
in JIT mode, so their numbers are meaningless. Simulators and emulators are
fine for checking that the app starts the run.

```bash
cd test_apps/benchmark_app
flutter run --release \
  --dart-define=BENCHMARK_SCENARIO=sessionReplay --dart-define=BENCHMARK_RUN=instrumented
```

The launch arguments Synthetics uses also work:

```bash
# Android
adb shell am start -n com.datadoghq.benchmarks.flutter/.MainActivity \
  --es synthetics.benchmark.scenario sessionReplay \
  --es synthetics.benchmark.run instrumented

# iOS Simulator
SIMCTL_CHILD_BENCHMARK_SCENARIO=sessionReplay SIMCTL_CHILD_BENCHMARK_RUN=instrumented \
  xcrun simctl launch --terminate-running-process booted com.datadoghq.benchmarks.flutter
```

Progress is logged with a `[Benchmark]` prefix.

## Synthetics setup

Build and upload with `scripts/build_and_upload.sh android|ios --upload` (see
the script header for the variables it needs). Android builds a universal APK,
because Synthetics can't install split APKs. iOS needs a development or
ad-hoc signed IPA.

Set the tests up like the native benchmarks:

* One **subtest** holds the steps. It only waits: chain **Wait** steps (300 s
  max each) for the duration you want. 9 to 14 minutes covers 4 to 6 laps.
* One **Baseline** and one **Instrumented** test, both using the subtest, on
  the same device model.
* Launch arguments:
  * iOS, *Process Arguments* (environment): `BENCHMARK_SCENARIO=<scenario>`,
    `BENCHMARK_RUN=baseline|instrumented`
  * Android, intent extras: `synthetics.benchmark.scenario=<scenario>`,
    `synthetics.benchmark.run=baseline|instrumented`
* Name the tests `[Benchmark][Flutter][Baseline|Instrumented|SubTest] <scenario>`
  and tag them `scenario:<scenario>`.

Compare the runs with the same `scenario`, `platform` and `device_model` tags,
split by `run`.

## App structure

| Path | Purpose |
|---|---|
| `lib/main.dart` | Starts the app through `runBenchmark` |
| `lib/benchmark/` | Launch arguments, SDK setup per run, vitals, frame timings |
| `lib/catalog/` | The catalog: `controls/`, `views/`, `composition_tree/` |
| `ios/Runner/Benchmark/`, `android/.../benchmark/` | Native launch arguments, CPU/memory sampling, metrics upload |
