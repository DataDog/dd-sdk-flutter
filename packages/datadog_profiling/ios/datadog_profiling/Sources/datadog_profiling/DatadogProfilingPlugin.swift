// Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
// This product includes software developed at Datadog (https://www.datadoghq.com/).
// Copyright 2016-Present Datadog, Inc.

import Flutter
import UIKit
import DatadogInternal
import DatadogProfiling

/// Enables the native Datadog profiler when the Dart plugin asks for it.
public class DatadogProfilingPlugin: NSObject, FlutterPlugin {
    /// Profiling is enabled once per process, even with several Flutter engines or hot restarts.
    private static var isEnabled = false

    public static func register(with registrar: FlutterPluginRegistrar) {
        let channel = FlutterMethodChannel(
            name: "datadog_sdk_flutter.profiling",
            binaryMessenger: registrar.messenger()
        )
        registrar.addMethodCallDelegate(DatadogProfilingPlugin(), channel: channel)
    }

    public func handle(_ call: FlutterMethodCall, result: @escaping FlutterResult) {
        guard call.method == "enable" else {
            result(FlutterMethodNotImplemented)
            return
        }

        let arguments = call.arguments as? [String: Any] ?? [:]
        guard let configuration = Profiling.Configuration(flutterArguments: arguments) else {
            result(
                FlutterError(code: "DatadogSdk:ContractViolation",
                             message: "Invalid parameter type in call to \(call.method)",
                             details: nil)
            )
            return
        }

        guard !Self.isEnabled else {
            consolePrint("⚠️ Profiling is already enabled; ignoring repeated enable call.", .warn)
            result(nil)
            return
        }
        Self.isEnabled = true
        Profiling.enable(with: configuration)
        result(nil)
    }
}

extension Profiling.Configuration {
    /// Builds a configuration from the channel arguments. Absent keys keep the native defaults.
    ///
    /// Returns `nil` when a value has the wrong type. An unparsable `customEndpoint` is
    /// ignored with a warning.
    init?(flutterArguments arguments: [String: Any]) {
        self.init()

        if let value = arguments["applicationLaunchSampleRate"] {
            guard let rate = value as? NSNumber else { return nil }
            applicationLaunchSampleRate = rate.floatValue
        }
        if let value = arguments["continuousSampleRate"] {
            guard let rate = value as? NSNumber else { return nil }
            continuousSampleRate = rate.floatValue
        }
        if let value = arguments["customEndpoint"] {
            guard let endpoint = value as? String else { return nil }
            if let url = URL(string: endpoint), url.scheme != nil {
                customEndpoint = url
            } else {
                consolePrint("⚠️ Ignoring invalid profiling customEndpoint: \(endpoint)", .warn)
            }
        }
    }
}
