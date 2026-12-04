# Flutter benchmark app

Measures how much CPU, memory and frame time the Datadog Flutter SDK costs,
starting with Session Replay, in [Synthetics Mobile App Testing](https://docs.datadoghq.com/synthetics/mobile_app_testing/).
It follows the iOS (`dd-sdk-ios/BenchmarkTests`) and Android
(`dd-sdk-android/sample/benchmark`) benchmark runners.

The app will be built on [Wonderous](https://github.com/gskinnerTeam/flutter-wonderous-app)
by gskinner. For now it is an empty app with the iOS and Android hosts set up:

* bundle ID / application ID `com.datadoghq.benchmarks.wonders`
* iOS 15, Swift Package Manager (Session Replay doesn't support CocoaPods)
* iOS `STRIP_STYLE = non-global`, so archived builds keep the FFI symbols
  Session Replay needs
