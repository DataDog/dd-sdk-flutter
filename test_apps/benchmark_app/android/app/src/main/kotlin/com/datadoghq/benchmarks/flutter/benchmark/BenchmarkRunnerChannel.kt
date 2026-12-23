/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2026-Present Datadog, Inc.
 */

package com.datadoghq.benchmarks.flutter.benchmark

import android.content.Intent
import android.os.Build
import io.flutter.plugin.common.BinaryMessenger
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel

/**
 * Native side of `BenchmarkRunnerChannel` (lib/benchmark/runner_channel.dart).
 *
 * - `getLaunchArguments`: the scenario and run Synthetics launched the app with.
 * - `startVitals`: starts sampling CPU and memory and uploading them.
 * - `recordGauges`: adds gauges measured in Dart to the next upload.
 */
internal class BenchmarkRunnerChannel private constructor(
    private val intent: Intent?
) : MethodChannel.MethodCallHandler {

    override fun onMethodCall(call: MethodCall, result: MethodChannel.Result) {
        when (call.method) {
            "getLaunchArguments" -> result.success(
                mapOf(
                    "scenario" to extra(EXTRA_SCENARIO, LEGACY_SCENARIO),
                    "run" to extra(EXTRA_RUN, LEGACY_RUN)
                )
            )

            "startVitals" -> {
                val intervalSeconds = call.argument<Int>("intervalSeconds")
                    ?: return result.error("bad_args", "intervalSeconds is required", null)
                if (vitals == null) {
                    val uploader = MetricsUploader(
                        apiKey = call.argument<String>("apiKey").orEmpty(),
                        site = call.argument<String>("site") ?: "us1"
                    )
                    vitals = BenchmarkVitals(
                        uploader = uploader,
                        tags = call.argument<List<String>>("tags").orEmpty() + deviceTags(),
                        intervalSeconds = intervalSeconds.toLong()
                    ).also { it.start() }
                }
                result.success(null)
            }

            "recordGauges" -> {
                val gauges = call.argument<Map<String, Number>>("gauges").orEmpty()
                val timestamp = call.argument<Number>("timestamp")?.toLong()
                    ?: (System.currentTimeMillis() / MILLIS_PER_SECOND)
                vitals?.record(gauges.mapValues { it.value.toDouble() }, timestamp)
                result.success(null)
            }

            else -> result.notImplemented()
        }
    }

    /**
     * Synthetics passes "Process Arguments" to Android apps as intent string
     * extras. The `BENCHMARK_*` names are accepted too, for `adb shell am start`.
     */
    private fun extra(vararg keys: String): String? {
        return keys.firstNotNullOfOrNull { key -> intent?.getStringExtra(key)?.takeIf { it.isNotEmpty() } }
    }

    private fun deviceTags(): List<String> = listOf(
        "platform:android",
        "device_model:${Build.MODEL}",
        "os_version:${Build.VERSION.RELEASE}"
    )

    companion object {
        private const val CHANNEL = "com.datadoghq.benchmarks/runner"

        // Same intent extras as the Android SDK benchmark app (sample/benchmark).
        private const val EXTRA_SCENARIO = "synthetics.benchmark.scenario"
        private const val EXTRA_RUN = "synthetics.benchmark.run"
        private const val LEGACY_SCENARIO = "BENCHMARK_SCENARIO"
        private const val LEGACY_RUN = "BENCHMARK_RUN"

        private const val MILLIS_PER_SECOND = 1000L

        /** One sampler per process, even if the activity is recreated. */
        @Volatile
        private var vitals: BenchmarkVitals? = null

        fun attach(messenger: BinaryMessenger, intent: Intent?) {
            MethodChannel(messenger, CHANNEL).setMethodCallHandler(BenchmarkRunnerChannel(intent))
        }
    }
}
