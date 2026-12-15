/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2026-Present Datadog, Inc.
 */

package com.datadoghq.benchmarks.wonders

import com.datadoghq.benchmarks.wonders.benchmark.BenchmarkRunnerChannel
import io.flutter.embedding.android.FlutterActivity
import io.flutter.embedding.engine.FlutterEngine

class MainActivity : FlutterActivity() {
    override fun configureFlutterEngine(flutterEngine: FlutterEngine) {
        super.configureFlutterEngine(flutterEngine)
        // Datadog benchmark: launch arguments and vitals (see the benchmark package).
        BenchmarkRunnerChannel.attach(flutterEngine.dartExecutor.binaryMessenger, intent)
    }
}
