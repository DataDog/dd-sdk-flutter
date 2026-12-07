# Flutter benchmark app

Measures how much CPU, memory and frame time the Datadog Flutter SDK costs,
starting with Session Replay. It runs in [Synthetics Mobile App Testing](https://docs.datadoghq.com/synthetics/mobile_app_testing/)
the same way as the iOS (`dd-sdk-ios/BenchmarkTests`) and Android
(`dd-sdk-android/sample/benchmark`) benchmark runners.

The app is [Wonderous](https://github.com/gskinnerTeam/flutter-wonderous-app)
by gskinner (MIT, see [WONDEROUS_LICENSE](WONDEROUS_LICENSE)). It has heavy
illustrations, parallax, custom fonts, blurs, network images, lists and
search, which makes it a realistic load for Session Replay.

## How it works

Synthetics can't reliably find Flutter widgets (Flutter draws everything in
one native view), so **the app drives itself**. Synthetics only launches it
with a scenario and a run, then waits.

1. The host reads the launch arguments (iOS: environment variables, Android:
   intent extras) and passes them to Dart over a method channel.
2. Native code samples CPU and memory on a background thread and uploads them
   to the Datadog metrics API every 10 seconds.
3. Dart sets up the SDK for the run and plays a scripted tour of the app
   (`lib/benchmark/tour/wonderous_tour.dart`). The tour repeats until the app is
   stopped. It sends Flutter frame timings with the vitals.

The tour sends pointer events through `GestureBinding.handlePointerEvent`, so
they are hit-tested like real touches. Scroll physics, RUM action tracking and
Session Replay touch recording all see them. The pauses are fixed, so both
runs do the same work at the same time.

One lap takes about 90 seconds:

* home carousel: swipe to the next wonder, then pull up to open it
* editorial: long scroll with parallax
* photo gallery: swipes, with images from the network
* artifacts carousel
* artifact search: type a query, scroll the results
* events list, then the global timeline
* back home

Every launch starts like a fresh install (intro screen, first wonder), and each
lap visits the next wonder.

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

Without a scenario, the app runs as plain Wonderous: no SDK and no tour.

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

Copy `benchmark_config.example.json` to `benchmark_config.json` (git-ignored)
and fill it in. It is compiled into the app with `--dart-define-from-file`:

* `DD_CLIENT_TOKEN`, `DD_APPLICATION_ID`: where the SDK under test sends RUM
  and replays.
* `DD_API_KEY`: used to submit the benchmark metrics. Without it, vitals are
  only logged (`[Benchmark] cpu=…` in the device logs).

Without SDK credentials, the SDK still runs with a placeholder token, but its
uploads are rejected.

## Running locally

Measure on a real device in release (or profile) mode. Debug builds run Dart
in JIT mode, so their numbers are meaningless. Simulators and emulators are
fine for checking the tour.

```bash
cd test_apps/benchmark_app
flutter run --release --dart-define-from-file=benchmark_config.json \
  --dart-define=BENCHMARK_SCENARIO=sessionReplay --dart-define=BENCHMARK_RUN=instrumented
```

The launch arguments Synthetics uses also work:

```bash
# Android
adb shell am start -n com.datadoghq.benchmarks.wonders/.MainActivity \
  --es synthetics.benchmark.scenario sessionReplay \
  --es synthetics.benchmark.run instrumented

# iOS Simulator
SIMCTL_CHILD_BENCHMARK_SCENARIO=sessionReplay SIMCTL_CHILD_BENCHMARK_RUN=instrumented \
  xcrun simctl launch --terminate-running-process booted com.datadoghq.benchmarks.wonders
```

Progress is logged with a `[Benchmark]` prefix.

## Synthetics setup

Build and upload with `scripts/build_and_upload.sh android|ios --upload` (see
the script header for the variables it needs). Android builds a universal APK,
because Synthetics can't install split APKs. iOS needs a development or
ad-hoc signed IPA.

Set the tests up like the native benchmarks (see the internal Confluence page
"Benchmarks iOS"):

* One **subtest** holds the steps. It only waits: chain **Wait** steps (300 s
  max each) for the duration you want. 6 to 10 minutes covers 4 to 7 laps.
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

## Changes from upstream Wonderous

Upstream commit: `30ccc36a276223ebbb85dbb290d6ff2facf001ed` (v2.2.7, November
2026). Benchmark code lives in `lib/benchmark/`,
`ios/Runner/Benchmark/` and `android/app/src/main/kotlin/.../benchmark/`.
Upstream files changed, each marked with a `Datadog benchmark` comment:

* `lib/main.dart`: starts the app through `Benchmark.run`.
* `lib/router.dart`: adds the RUM navigation observer and names pages after
  their route, for RUM view names.
* Google Maps (`google_maps_flutter`) is removed. It needs an API key and
  network tiles, and renders natively, so its cost would vary between runs.
  `StaticMapPlaceholder` replaces it in the editorial screen and the
  fullscreen map (`assets.dart`, `editorial_screen.dart`,
  `_scrolling_content.dart`, `fullscreen_maps_viewer.dart`).
* The iOS home screen widget (`home_widget`) is removed, because signing its
  extension needs an extra App Group and profile. `NativeWidgetService` is a
  no-op.
* `lib/ui/wonder_illustrations/common/illustration_piece.dart`: a leading
  blank line removed so the repo's `dart format` check passes.
* The iOS and Android hosts are freshly generated (bundle ID
  `com.datadoghq.benchmarks.wonders`, no macOS/Windows/web). iOS uses Swift
  Package Manager, targets iOS 15 and strips only non-global symbols, which
  Session Replay's FFI needs.

To move to a newer Wonderous, copy its `lib/` and `assets/` over this app and
re-apply the changes above. `grep -rn "Datadog benchmark" lib` lists them.
