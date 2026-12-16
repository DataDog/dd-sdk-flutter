/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2016-Present Datadog, Inc.
 */
package com.datadoghq.flutter.profiling

import android.annotation.SuppressLint
import android.os.Build
import android.util.Log
import com.datadog.android.profiling.ExperimentalProfilingApi
import com.datadog.android.profiling.Profiling
import com.datadog.android.profiling.ProfilingConfiguration
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result

/**
 * Enables the native Datadog profiler when the Dart plugin asks for it.
 *
 * [sdkInt] and [enableProfiling] are injectable for tests. The default [enableProfiling] must only
 * be invoked on API 35 or later.
 */
@OptIn(ExperimentalProfilingApi::class)
class DatadogProfilingPlugin(
    private val sdkInt: () -> Int = { Build.VERSION.SDK_INT },
    @SuppressLint("NewApi")
    private val enableProfiling: (ProfilingConfiguration) -> Unit = { Profiling.enable(it) }
) : FlutterPlugin, MethodCallHandler {
    private var channel: MethodChannel? = null

    override fun onAttachedToEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(binding.binaryMessenger, CHANNEL_NAME).also {
            it.setMethodCallHandler(this)
        }
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel?.setMethodCallHandler(null)
        channel = null
    }

    override fun onMethodCall(call: MethodCall, result: Result) {
        if (call.method != "enable") {
            result.notImplemented()
            return
        }

        val configuration = try {
            @Suppress("UNCHECKED_CAST")
            buildConfiguration((call.arguments as? Map<String, Any?>) ?: emptyMap())
        } catch (e: ClassCastException) {
            result.error(
                "DatadogSdk:ContractViolation",
                "Invalid parameter type in call to ${call.method}",
                e.message
            )
            return
        }

        if (sdkInt() >= MIN_SDK_INT) {
            enableProfiling(configuration)
        } else {
            Log.w(TAG, "Profiling requires Android 15 (API 35) or later; skipping.")
        }
        result.success(null)
    }

    private companion object {
        const val CHANNEL_NAME = "datadog_sdk_flutter.profiling"
        const val TAG = "DatadogProfiling"
        const val MIN_SDK_INT = 35
    }
}

/**
 * Builds a configuration from the channel arguments. Absent keys keep the native defaults.
 *
 * Throws [ClassCastException] when a value has the wrong type.
 */
@OptIn(ExperimentalProfilingApi::class)
internal fun buildConfiguration(args: Map<String, Any?>): ProfilingConfiguration {
    val builder = ProfilingConfiguration.Builder()
    (args["applicationLaunchSampleRate"] as Number?)?.let {
        builder.setApplicationLaunchSampleRate(it.toFloat())
    }
    (args["continuousSampleRate"] as Number?)?.let {
        builder.setContinuousSampleRate(it.toFloat())
    }
    (args["customEndpoint"] as String?)?.let { builder.useCustomEndpoint(it) }
    (args["enableAnrTrigger"] as Boolean?)?.let { builder.enableAnrTrigger(it) }
    return builder.build()
}
