# ffe_perf_benchmark

Startup and evaluation benchmark for the released `datadog_flags` OpenFeature provider.
The app uses the version on pub.dev, not the package in this repository.

## How it works

1. `tool/run_bench.dart` runs on the host. It serves one job at a time on port 8642.
2. The app gets the job (`127.0.0.1` on the iOS simulator, `10.0.2.2` on the Android emulator).
3. The app runs the job and posts the result back. The driver writes one raw JSON file for each series.

The app records these marks in microseconds from the start of initialization:

| Mark | Event |
| --- | --- |
| `context_set` | `setEvaluationContextAndWait` returned. |
| `cache_read_start`, `cache_read_done` | The SDK read the assignment store. |
| `request_sent` | The SDK started the precompute request. |
| `response_headers` | The response headers arrived. |
| `response_received` | The response body arrived. |
| `parse_done` | The SDK decoded the response and started the store write. |
| `cache_written` | The store write finished. |
| `ready` | The provider emitted `READY`. |
| `first_value` | The provider first resolved the probe flag without an error (1 ms polling). |

Modes:

* `cold`: clear app data, launch, initialize. Odd runs use a repeated targeting key; even runs use a new key.
* `warm`: one priming launch, then launches that keep the stored assignments.
* `lookup`: call each `get*Details` and each workflow flag `--iterations` times, with exposures on and off.
  Each sample is the time of a batch of 100 calls divided by 100.

## Run

Flutter supports only debug builds on the iOS simulator, so iOS results are JIT results.
Android uses a release (AOT) build.

```bash
flutter build ios --simulator --debug
flutter build apk --release
```

Copy the inputs template and set the client token environment variables it names:

```bash
cp bench_inputs.example.json bench_inputs.local.json
```

```bash
dart run tool/run_bench.dart --platform ios --device <udid> --inputs bench_inputs.local.json --profile small --mode cold --runs 50 --install build/ios/iphonesimulator/Runner.app --out raw
```

Timed runs need the Mac benchmark lock at `/tmp/ffe-perf-mac.lock`. Use `--no-timed` for a smoke test.
