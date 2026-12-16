import Flutter
import UIKit

@main
@objc class AppDelegate: FlutterAppDelegate, FlutterImplicitEngineDelegate {
  func didInitializeImplicitFlutterEngine(_ engineBridge: FlutterImplicitEngineBridge) {
    GeneratedPluginRegistrant.register(with: engineBridge.pluginRegistry)
    // Datadog benchmark: launch arguments and vitals (ios/Runner/Benchmark).
    if let registrar = engineBridge.pluginRegistry.registrar(forPlugin: "BenchmarkRunnerPlugin") {
      BenchmarkRunnerPlugin.register(with: registrar)
    }
  }
}
