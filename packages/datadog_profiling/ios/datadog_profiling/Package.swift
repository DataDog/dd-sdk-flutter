// swift-tools-version: 5.9
// The swift-tools-version declares the minimum version of Swift required to build this package.

import PackageDescription

let package = Package(
    name: "datadog_profiling",
    platforms: [
        .iOS("15.0")
    ],
    products: [
        .library(name: "datadog-profiling", targets: ["datadog_profiling"])
    ],
    dependencies: [
        .package(url: "https://github.com/Datadog/dd-sdk-ios.git", branch: "develop"),
        .package(name: "FlutterFramework", path: "../FlutterFramework")
    ],
    targets: [
        .target(
            name: "datadog_profiling",
            dependencies: [
                .product(name: "FlutterFramework", package: "FlutterFramework"),
                .product(name: "DatadogCore", package: "dd-sdk-ios"),
                .product(name: "DatadogProfiling", package: "dd-sdk-ios")
            ],
            resources: []
        )
    ]
)
