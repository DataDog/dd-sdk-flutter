// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2026-Present Datadog, Inc.

import Flutter
import Foundation
import UIKit

/// Native side of `BenchmarkRunnerChannel` (lib/benchmark/runner_channel.dart).
///
/// - `getLaunchArguments`: the scenario and run Synthetics launched the app with.
/// - `startVitals`: starts sampling CPU and memory and uploading them.
/// - `recordGauges`: adds gauges measured in Dart to the next upload.
final class BenchmarkRunnerPlugin: NSObject, FlutterPlugin {
    private var vitals: BenchmarkVitals?

    static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(
            name: "com.datadoghq.benchmarks/runner",
            binaryMessenger: registrar.messenger()
        )
        let instance = BenchmarkRunnerPlugin()
        registrar.addMethodCallDelegate(instance, channel: channel)
        registrar.publish(instance)
    }

    func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        switch call.method {
        case "getLaunchArguments":
            result([
                "scenario": Self.launchValue("BENCHMARK_SCENARIO"),
                "run": Self.launchValue("BENCHMARK_RUN")
            ])

        case "startVitals":
            guard
                let args = call.arguments as? [String: Any],
                let intervalSeconds = args["intervalSeconds"] as? Int
            else {
                return result(FlutterError(code: "bad_args", message: "Expected intervalSeconds", details: nil))
            }
            if vitals == nil {
                let uploader = MetricsUploader(
                    apiKey: args["apiKey"] as? String ?? "",
                    site: args["site"] as? String ?? "us1"
                )
                let vitals = BenchmarkVitals(
                    uploader: uploader,
                    tags: (args["tags"] as? [String] ?? []) + Self.deviceTags(),
                    interval: TimeInterval(intervalSeconds)
                )
                vitals.start()
                self.vitals = vitals
            }
            result(nil)

        case "recordGauges":
            guard
                let args = call.arguments as? [String: Any],
                let gauges = args["gauges"] as? [String: NSNumber]
            else {
                return result(FlutterError(code: "bad_args", message: "Expected gauges", details: nil))
            }
            let timestamp = (args["timestamp"] as? NSNumber)?.int64Value ?? Int64(Date().timeIntervalSince1970)
            vitals?.record(gauges: gauges.mapValues { $0.doubleValue }, timestamp: timestamp)
            result(nil)

        default:
            result(FlutterMethodNotImplemented)
        }
    }

    /// Synthetics passes "Process Arguments" as environment variables. Also
    /// accepts `-BENCHMARK_SCENARIO value` launch arguments (read through
    /// `UserDefaults`), which Xcode schemes and `simctl launch` can set.
    private static func launchValue(_ key: String) -> String? {
        if let value = ProcessInfo.processInfo.environment[key], !value.isEmpty {
            return value
        }
        if let value = UserDefaults.standard.string(forKey: key), !value.isEmpty {
            return value
        }
        return nil
    }

    private static func deviceTags() -> [String] {
        var systemInfo = utsname()
        uname(&systemInfo)
        let model = withUnsafeBytes(of: &systemInfo.machine) { buffer in
            String(bytes: buffer.prefix(while: { $0 != 0 }), encoding: .utf8) ?? "unknown"
        }
        return [
            "platform:ios",
            "device_model:\(model)",
            "os_version:\(UIDevice.current.systemVersion)"
        ]
    }
}
