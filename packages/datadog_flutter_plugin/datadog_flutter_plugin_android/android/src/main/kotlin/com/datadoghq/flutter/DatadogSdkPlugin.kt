/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2016-Present Datadog, Inc.
 */
package com.datadoghq.flutter

import android.util.Log
import com.datadog.android.Datadog
import com.datadog.android.DatadogSite
import com.datadog.android._InternalProxy
import com.datadog.android.api.context.DatadogContext
import com.datadog.android.api.feature.Feature
import com.datadog.android.api.feature.FeatureSdkCore
import com.datadog.android.core.InternalSdkCore
import com.datadog.android.core.configuration.BatchProcessingLevel
import com.datadog.android.core.configuration.Configuration
import com.datadog.android.internal.rum.rumContext
import com.datadog.android.log.Logs
import com.datadog.android.ndk.NdkCrashReports
import com.datadog.android.privacy.TrackingConsent
import com.datadog.android.rum.GlobalRumMonitor
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.MethodCallHandler
import io.flutter.plugin.common.MethodChannel.Result
import java.util.concurrent.ExecutorService
import java.util.concurrent.SynchronousQueue
import java.util.concurrent.ThreadPoolExecutor
import java.util.concurrent.TimeUnit

@Suppress("LargeClass")
class DatadogSdkPlugin : FlutterPlugin, MethodCallHandler {
    companion object {
        const val CONTRACT_VIOLATION = "DatadogSdk:ContractViolation"
        const val INVALID_OPERATION = "DatadogSdk:InvalidOperation"
        const val ARG_VALUE = "value"
        const val ARG_EXTRA_INFO = "extraInfo"

        // Flutter can destroy / recreate the plugin object if the engine detaches. If you use the
        // back button on the first screen, for example, this will detach the Flutter engine
        // but the application will still be running. We keep the configuration separate
        // from the plugin to warn about reinitialization.
        var previousConfiguration: Map<String, Any?>? = null

        // Created when the SDK is initialized or attached to, and cleared when it's stopped.
        @Volatile
        private var coreContextReader: CoreContextReader? = null

        /**
         * Returns the current Datadog context, waiting at most
         * [CoreContextReader.DEFAULT_TIMEOUT_MS] for it, or `null` if the SDK isn't initialized.
         * Called on the Flutter UI thread, so the wait is bounded. See [CoreContextReader].
         */
        fun getCoreContext(): DatadogContext? = coreContextReader?.read()

        // Creates the reader, or replaces it if the SDK instance has changed since, for example
        // when a native host stopped and restarted the SDK before attaching again.
        internal fun ensureCoreContextReader() {
            if (!Datadog.isInitialized()) return
            val core = Datadog.getInstance() as? InternalSdkCore ?: return
            if (coreContextReader?.core !== core) {
                coreContextReader = CoreContextReader(core)
            }
        }

        internal fun clearCoreContextReader() {
            coreContextReader = null
        }

        fun getRumSessionId(context: DatadogContext): String? =
            context.featuresContext[Feature.RUM_FEATURE_NAME]?.rumContext()?.sessionId

        fun getRumSessionSampleRate(context: DatadogContext): Float? =
            context.featuresContext[Feature.RUM_FEATURE_NAME]?.rumContext()?.sessionSampleRate

        // Published by native tracing, or by Flutter's [TracingContextFeature] stand-in.
        fun getTraceSampleRate(context: DatadogContext): Float? =
            (
                context.featuresContext[Feature.TRACING_FEATURE_NAME]
                    ?.get(TracingContextFeature.TRACE_SAMPLE_RATE_KEY) as? Number
                )?.toFloat()
    }

    data class ConfigurationTelemetryOverrides(
        var trackViewsManually: Boolean = true,
        var trackInteractions: Boolean = false,
        var trackErrors: Boolean = false,
        var trackNetworkRequests: Boolean = false,
        var trackNativeViews: Boolean = false,
        var trackCrossPlatformLongTasks: Boolean = false,
        var trackFlutterPerformance: Boolean = false,
        var dartVersion: String? = null,
        var trackResourceHeaders: String? = null
    )

    private lateinit var channel: MethodChannel
    private var binding: FlutterPlugin.FlutterPluginBinding? = null

    internal val telemetryOverrides = ConfigurationTelemetryOverrides()

    // Only used to shutdown Datadog in debug builds
    private val executor: ExecutorService = ThreadPoolExecutor(
        0,
        1,
        30L,
        TimeUnit.SECONDS,
        SynchronousQueue()
    )

    internal val logsPlugin: DatadogLogsPlugin = DatadogLogsPlugin()
    internal val rumPlugin: DatadogRumPlugin = DatadogRumPlugin()

    override fun onAttachedToEngine(
        flutterPluginBinding: FlutterPlugin.FlutterPluginBinding
    ) {
        channel = MethodChannel(flutterPluginBinding.binaryMessenger, "datadog_sdk_flutter")
        channel.setMethodCallHandler(this)

        binding = flutterPluginBinding

        logsPlugin.attachToEngine(flutterPluginBinding)
        rumPlugin.attachToEngine(flutterPluginBinding)
    }

    @Suppress("LongMethod")
    override fun onMethodCall(call: MethodCall, result: Result) {
        when (call.method) {
            "initialize" -> {
                val configArg = call.argument<Map<String, Any?>>("configuration")
                val trackingConsent = call.argument<String>("trackingConsent")?.let {
                    parseTrackingConsent(it)
                }
                if (configArg != null && trackingConsent != null) {
                    if (!Datadog.isInitialized()) {
                        initialize(configArg, trackingConsent)
                        previousConfiguration = configArg
                    } else if (configArg != previousConfiguration) {
                        // Maybe use DevLogger instead?
                        Log.e(DATADOG_FLUTTER_TAG, MESSAGE_INVALID_REINITIALIZATION)
                    }
                    ensureCoreContextReader()
                    telemetryOverrides.dartVersion = call.argument<String>("dartVersion")
                    telemetryOverrides.trackResourceHeaders =
                        call.argument<String>("trackResourceHeaders")
                    result.success(null)
                } else {
                    result.missingParameter(call.method)
                }
            }
            "attachToExisting" -> {
                if (Datadog.isInitialized()) {
                    ensureCoreContextReader()
                    val attachResult = attachToExisting(call.argument<Number>("traceSampleRate"))
                    result.success(attachResult)
                } else {
                    Log.e(DATADOG_FLUTTER_TAG, MESSAGE_NO_EXISTING_INSTANCE)
                    result.success(null)
                }
            }
            "setSdkVerbosity" -> {
                val value = call.argument<String>(ARG_VALUE)
                if (value != null) {
                    val verbosity = parseCoreLoggerLevel(value)
                    Datadog.setVerbosity(verbosity)
                    result.success(null)
                } else {
                    result.missingParameter(call.method)
                }
            }
            "setTrackingConsent" -> {
                val value = call.argument<String>(ARG_VALUE)
                if (value != null) {
                    val trackingConsent = parseTrackingConsent(value)
                    if (trackingConsent != TrackingConsent.NOT_GRANTED) {
                        println("Stop")
                    }
                    Datadog.setTrackingConsent(trackingConsent)
                    result.success(null)
                } else {
                    result.missingParameter(call.method)
                }
            }
            "setUserInfo" -> {
                val id = call.argument<String>("id")
                val name = call.argument<String>("name")
                val email = call.argument<String>("email")
                val extraInfo = call.argument<Map<String, Any?>>(ARG_EXTRA_INFO)
                if (id != null && extraInfo != null) {
                    Datadog.setUserInfo(id, name, email, extraInfo)
                    result.success(null)
                } else {
                    result.missingParameter(call.method)
                }
            }
            "addUserExtraInfo" -> {
                val extraInfo = call.argument<Map<String, Any?>>(ARG_EXTRA_INFO)
                if (extraInfo != null) {
                    Datadog.addUserProperties(extraInfo)
                    result.success(null)
                } else {
                    result.missingParameter(call.method)
                }
            }
            "clearUserInfo" -> {
                Datadog.clearUserInfo()
                result.success(null)
            }
            "setAccountInfo" -> {
                val id = call.argument<String>("id")
                val name = call.argument<String>("name")
                val extraInfo = call.argument<Map<String, Any?>>(ARG_EXTRA_INFO)
                if (id != null && extraInfo != null) {
                    Datadog.setAccountInfo(id, name, extraInfo)
                    result.success(null)
                } else {
                    result.missingParameter(call.method)
                }
            }
            "addAccountExtraInfo" -> {
                val extraInfo = call.argument<Map<String, Any?>>(ARG_EXTRA_INFO)
                if (extraInfo != null) {
                    Datadog.addAccountExtraInfo(extraInfo)
                    result.success(null)
                } else {
                    result.missingParameter(call.method)
                }
            }
            "clearAccountInfo" -> {
                Datadog.clearAccountInfo()
                result.success(null)
            }
            "telemetryDebug" -> {
                val message = call.argument<String>("message")
                if (message != null) {
                    Datadog._internalProxy()._telemetry.debug(message)
                    result.success(null)
                } else {
                    result.missingParameter(call.method)
                }
            }
            "telemetryError" -> {
                val message = call.argument<String>("message")
                if (message != null) {
                    val stack = call.argument<String>("stack")
                    val kind = call.argument<String>("kind")
                    Datadog._internalProxy()._telemetry.error(message, stack, kind)
                    result.success(null)
                } else {
                    result.missingParameter(call.method)
                }
            }
            "updateTelemetryConfiguration" -> {
                updateTelemetryConfiguration(call)
                result.success(null)
            }
            "clearAllData" -> {
                Datadog.clearAllData()
                result.success(null)
            }
            "flush" -> {
                invokePrivateFlush(result)
            }
            "flushAndDeinitialize" -> {
                invokePrivateShutdown(result)
            }
            else -> {
                result.notImplemented()
            }
        }
    }

    fun initialize(encoded: Map<String, Any?>, trackingConsent: TrackingConsent) {
        var configBuilder = configurationBuilderFromEncoded(encoded)
        if (configBuilder == null) {
            return
        }

        binding?.let {
            Datadog.initialize(
                it.applicationContext,
                configBuilder.build(),
                trackingConsent
            )
            (encoded["nativeCrashReportEnabled"] as? Boolean)?.let {
                if (it) {
                    NdkCrashReports.enable()
                }
            }
        }
    }

    @Suppress("ComplexMethod", "FunctionMaxLength")
    fun configurationBuilderFromEncoded(encoded: Map<String, Any?>): Configuration.Builder? {
        val clientToken = encoded["clientToken"] as? String
        val env = encoded["env"] as? String
        if (clientToken == null || env == null) {
            return null
        }

        val service = encoded["service"] as? String
        var needsClearTextHttp = false
        var variant = ""
        (encoded["additionalConfig"] as? Map<String, Any?>)?.let {
            variant = (it["_dd.variant"] as? String) ?: ""
            needsClearTextHttp = (it["_dd.needsClearTextHttp"] as? Boolean) ?: false
        }

        var builder = Configuration.Builder(clientToken, env, variant, service)

        (encoded["site"] as? String)?.let {
            builder = builder.useSite(parseSite(it))
        }

        if (needsClearTextHttp) {
            builder = _InternalProxy.allowClearTextHttp(builder)
        }

        (encoded["batchSize"] as? String)?.let {
            builder = builder.setBatchSize(parseBatchSize(it))
        }
        (encoded["uploadFrequency"] as? String)?.let {
            builder = builder.setUploadFrequency(parseUploadFrequency(it))
        }
        (encoded["batchProcessingLevel"] as? String)?.let {
            builder = builder.setBatchProcessingLevel(parseBatchProcessingLevel(it))
        }
        (encoded["additionalConfig"] as? Map<String, Any>)?.let {
            builder = builder.setAdditionalConfiguration(it)
        }
        (encoded["nativeCrashReportEnabled"] as? Boolean)?.let {
            builder = builder.setCrashReportsEnabled(it)
        }

        return builder
    }

    private fun attachToExisting(traceSampleRate: Number?): Map<String, Any> {
        val loggingEnabled = Logs.isEnabled()
        val rumEnabled = GlobalRumMonitor.isRegistered()

        // As when Flutter enables RUM: report the rate Flutter samples its traces with, unless
        // native tracing is enabled and reports its own.
        val sdkCore = Datadog.getInstance() as? FeatureSdkCore
        if (rumEnabled && traceSampleRate != null && sdkCore != null) {
            TracingContextFeature.publishTraceSampleRate(sdkCore, traceSampleRate.toFloat())
        }

        return mapOf<String, Any>(
            "loggingEnabled" to loggingEnabled,
            "rumEnabled" to rumEnabled
        )
    }

    private fun updateTelemetryConfiguration(call: MethodCall) {
        var isValid = true

        val option = call.argument<String>("option")
        val value = call.argument<Boolean>(ARG_VALUE)
        if (option != null && value != null) {
            when (option) {
                "trackViewsManually" -> telemetryOverrides.trackViewsManually = value
                "trackInteractions" -> telemetryOverrides.trackInteractions = value
                "trackErrors" -> telemetryOverrides.trackErrors = value
                "trackNetworkRequests" -> telemetryOverrides.trackNetworkRequests = value
                "trackNativeViews" -> telemetryOverrides.trackNativeViews = value
                "trackCrossPlatformLongTasks" ->
                    telemetryOverrides.trackCrossPlatformLongTasks = value
                "trackFlutterPerformance" -> telemetryOverrides.trackFlutterPerformance = value
                else -> isValid = false
            }
        } else {
            isValid = false
        }

        if (isValid) {
            rumPlugin.telemetryOverrides = telemetryOverrides
        } else {
            Datadog._internalProxy()._telemetry.debug(
                String.format(MESSAGE_BAD_TELEMETRY_CONFIG, option, value)
            )
        }
    }

    private fun invokePrivateFlush(result: Result) {
        // This drains pending data and shuts down the SDK's executors, which
        // closes any open RUM action scopes so their events get written before
        // the upload runs.
        executor.submit {
            Datadog._internalProxy().flushAndShutdownExecutors()
        }.get()

        result.success(null)
    }

    private fun invokePrivateShutdown(result: Result) {
        executor.submit {
            Datadog._internalProxy().flushAndShutdownExecutors()
            Datadog.stopInstance()
            clearCoreContextReader()
        }.get()

        result.success(null)
    }

    override fun onDetachedFromEngine(binding: FlutterPlugin.FlutterPluginBinding) {
        channel.setMethodCallHandler(null)

        logsPlugin.detachFromEngine()
        rumPlugin.detachFromEngine()
    }
}

internal fun parseTrackingConsent(trackingConsent: String): TrackingConsent {
    return when (trackingConsent) {
        "TrackingConsent.granted" -> TrackingConsent.GRANTED
        "TrackingConsent.notGranted" -> TrackingConsent.NOT_GRANTED
        "TrackingConsent.pending" -> TrackingConsent.PENDING
        else -> TrackingConsent.PENDING
    }
}

internal fun parseSite(site: String): DatadogSite {
    return when (site) {
        "DatadogSite.us1" -> DatadogSite.US1
        "DatadogSite.us3" -> DatadogSite.US3
        "DatadogSite.us5" -> DatadogSite.US5
        "DatadogSite.eu1" -> DatadogSite.EU1
        "DatadogSite.us1Fed" -> DatadogSite.US1_FED
        "DatadogSite.ap1" -> DatadogSite.AP1
        "DatadogSite.ap2" -> DatadogSite.AP2
        else -> DatadogSite.US1
    }
}

internal fun parseCoreLoggerLevel(level: String): Int {
    return when (level) {
        "CoreLoggerLevel.debug" -> Log.DEBUG
        "CoreLoggerLevel.warn" -> Log.WARN
        "CoreLoggerLevel.error" -> Log.ERROR
        "CoreLoggerLevel.critical" -> Log.ASSERT
        else -> Log.INFO
    }
}

internal fun parseBatchProcessingLevel(level: String): BatchProcessingLevel {
    return when (level) {
        "BatchProcessingLevel.low" -> BatchProcessingLevel.LOW
        "BatchProcessingLevel.medium" -> BatchProcessingLevel.MEDIUM
        "BatchProcessingLevel.high" -> BatchProcessingLevel.HIGH
        else -> BatchProcessingLevel.MEDIUM
    }
}

internal const val DATADOG_FLUTTER_TAG = "DatadogFlutter"

internal const val MESSAGE_INVALID_REINITIALIZATION =
    "🔥 Reinitializing the DatadogSDK with different options, even after a hot restart, is not" +
        " supported. Cold restart your application to change your current configuration."

internal const val MESSAGE_NO_EXISTING_INSTANCE =
    "🔥 attachToExisting was called, but no existing instance of the Datadog SDK exists." +
        " Make sure to initialize the Native Datadog SDK before calling attachToExisting."

internal const val MESSAGE_BAD_TELEMETRY_CONFIG =
    "Attempting to set telemetry configuration option '%s' to '%s', which is invalid."
