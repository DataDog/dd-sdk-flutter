/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2016-Present Datadog, Inc.
 */
package com.datadoghq.flutter

import android.content.Context
import android.util.Log
import com.datadog.android.api.SdkCore
import com.datadog.android.core.configuration.BatchSize
import com.datadog.android.core.configuration.UploadFrequency
import com.datadog.android.event.EventMapper
import com.datadog.android.rum.ExperimentalRumApi
import com.datadog.android.rum.GlobalRumMonitor
import com.datadog.android.rum.Rum
import com.datadog.android.rum.RumActionType
import com.datadog.android.rum.RumAttributes
import com.datadog.android.rum.RumConfiguration
import com.datadog.android.rum.RumErrorSource
import com.datadog.android.rum.RumMonitor
import com.datadog.android.rum.RumPerformanceMetric
import com.datadog.android.rum.RumResourceKind
import com.datadog.android.rum.RumResourceMethod
import com.datadog.android.rum._RumInternalProxy
import com.datadog.android.rum.configuration.VitalsUpdateFrequency
import com.datadog.android.rum.metric.networksettled.TimeBasedInitialResourceIdentifier
import com.datadog.android.rum.operations.FailureReason
import com.datadog.android.rum.timeseries.TimeseriesConfiguration
import com.datadog.android.rum.timeseries.TimeseriesType
import com.datadog.android.rum.tracking.ViewTrackingStrategy
import com.datadog.android.telemetry.model.TelemetryConfigurationEvent
import io.flutter.embedding.engine.FlutterEngine
import io.flutter.embedding.engine.plugins.FlutterPlugin
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.flutter.plugin.common.MethodChannel.Result
import java.lang.ClassCastException
import java.util.concurrent.TimeUnit
import kotlin.time.Duration.Companion.seconds

@OptIn(ExperimentalRumApi::class)
class DatadogRumPlugin : MethodChannel.MethodCallHandler {
    companion object {
        const val PARAM_AT = "at"
        const val PARAM_DURATION = "duration"
        const val PARAM_KEY = "key"
        const val PARAM_KEYS = "keys"
        const val PARAM_VALUE = "value"
        const val PARAM_NAME = "name"
        const val PARAM_ATTRIBUTES = "attributes"
        const val PARAM_URL = "url"
        const val PARAM_HTTP_METHOD = "httpMethod"
        const val PARAM_KIND = "kind"
        const val PARAM_STATUS_CODE = "statusCode"
        const val PARAM_SIZE = "size"
        const val PARAM_MESSAGE = "message"
        const val PARAM_SOURCE = "source"
        const val PARAM_STACK_TRACE = "stackTrace"
        const val PARAM_ERROR_TYPE = "errorType"
        const val PARAM_TYPE = "type"
        const val PARAM_BUILD_TIMES = "buildTimes"
        const val PARAM_RASTER_TIMES = "rasterTimes"
        const val PARAM_OVERWRITE = "overwrite"
        const val PARAM_OPERATION_KEY = "operationKey"
        const val PARAM_FAILURE_REASON = "failureReason"

        // See DatadogSdkPlugin's description of this same member
        private var previousConfiguration: Map<String, Any?>? = null

        // Static instance of the event mapper
        internal val eventMapper: DatadogRumEventMapper = DatadogRumEventMapper()

        // For testing purposes only
        internal fun resetConfig() {
            previousConfiguration = null
        }

        @JvmStatic
        fun setRumEventMapper(mapper: DatadogRumEventMapper.EventMapper) {
            eventMapper.eventMapper = mapper
        }
    }

    private lateinit var channel: MethodChannel
    private lateinit var binding: FlutterPlugin.FlutterPluginBinding

    var rum: RumMonitor? = null
        internal set

    // Might need a better way to deal with this. There's weird shared responsibility for
    // telemetry between the core and RUM.
    var telemetryOverrides: DatadogSdkPlugin.ConfigurationTelemetryOverrides? = null

    // Reports Flutter's first frame for TTID, which is drawn after the first native frame.
    private val firstFrameTracker = FlutterFirstFrameTracker()

    fun attachToEngine(flutterPluginBinding: FlutterPlugin.FlutterPluginBinding) {
        channel = MethodChannel(flutterPluginBinding.binaryMessenger, "datadog_sdk_flutter.rum")
        channel.setMethodCallHandler(this)

        binding = flutterPluginBinding

        // The engine's renderer is the only view of when Flutter first paints its UI.
        @Suppress("DEPRECATION")
        val engine: FlutterEngine? = flutterPluginBinding.flutterEngine
        firstFrameTracker.observe(engine?.renderer?.let { FlutterRendererFirstFrameSource(it) })
    }

    fun detachFromEngine() {
        channel.setMethodCallHandler(null)
    }

    override fun onMethodCall(call: MethodCall, result: Result) {
        if (call.method == "enable") {
            enable(call, result)
            return
        }

        if (!ensureRumEnabled(call, result)) {
            return
        }

        try {
            when (call.method) {
                "deinitialize" -> deinitialize(call, result)
                "getCurrentSessionId" -> getCurrentSessionId(call, result)
                "startView" -> startView(call, result)
                "stopView" -> stopView(call, result)
                "addTiming" -> addTiming(call, result)
                "addViewLoadingTime" -> addViewLoadingTime(call, result)
                "startResource" -> startResource(call, result)
                "stopResource" -> stopResource(call, result)
                "stopResourceWithError" -> stopResourceWithError(call, result)
                "addError" -> addError(call, result)
                "addAction" -> addAction(call, result)
                "startAction" -> startAction(call, result)
                "stopAction" -> stopAction(call, result)
                "addAttribute" -> addAttribute(call, result)
                "removeAttribute" -> removeAttribute(call, result)
                "addViewAttributes" -> addViewAttributes(call, result)
                "removeViewAttributes" -> removeViewAttributes(call, result)
                "reportLongTask" -> reportLongTask(call, result)
                "updatePerformanceMetrics" -> updatePerformanceMetrics(call, result)
                "addFeatureFlagEvaluation" -> addFeatureFlagEvaluation(call, result)
                "startOperation" -> startOperation(call, result)
                "succeedOperation" -> succeedOperation(call, result)
                "failOperation" -> failOperation(call, result)
                "setInternalViewAttribute" -> setInternalViewAttribute(call, result)
                "stopSession" -> stopSession(call, result)
                "reportAppFullyDisplayed" -> reportAppFullyDisplayed(call, result)
                else -> {
                    result.notImplemented()
                }
            }
        } catch (e: ClassCastException) {
            result.error(
                DatadogSdkPlugin.CONTRACT_VIOLATION,
                e.toString(),
                mapOf(
                    "methodName" to call.method
                )
            )
        }
    }

    private fun ensureRumEnabled(call: MethodCall, result: Result): Boolean {
        // Because multiple Flutter Engines, Flutter Isolates, and Hybrid applications
        // can initialize RUM in any order, we check to see if RUM already exists on every
        // call and associate it properly if it does.
        if (rum == null) {
            if (GlobalRumMonitor.isRegistered()) {
                rum = GlobalRumMonitor.get()
            } else {
                result.invalidOperation(
                    "Attempting to call ${call.method} on RUM when it has not been enabled"
                )
            }
        }
        return rum != null
    }

    private fun enable(call: MethodCall, result: Result) {
        val encodedConfig = call.argument<Map<String, Any?>>("configuration")
        val applicationId = encodedConfig?.get("applicationId") as? String
        if (previousConfiguration == null) {
            if (encodedConfig != null && applicationId != null) {
                var configBuilder = RumConfiguration.Builder(applicationId)
                    .withEncoded(encodedConfig)

                configBuilder = _RumInternalProxy.setTelemetryConfigurationEventMapper(
                    configBuilder,
                    object : EventMapper<TelemetryConfigurationEvent> {
                        override fun map(
                            event: TelemetryConfigurationEvent
                        ): TelemetryConfigurationEvent {
                            return mapTelemetryConfiguration(event)
                        }
                    }
                )
                // Common initialization
                configBuilder = configBuilder
                    .disableUserInteractionTracking()
                    .useViewTrackingStrategy(NoOpViewTrackingStrategy)
                    .setLastInteractionIdentifier(null)

                // Mapper initialization
                configBuilder = attachEventMappers(encodedConfig, configBuilder)

                val reportsFirstFrame = firstFrameTracker.canReport
                if (reportsFirstFrame) {
                    configBuilder = _RumInternalProxy.setReportsAppDisplayInitializedManually(
                        configBuilder,
                        true
                    )
                }

                Rum.enable(configBuilder.build())
                val monitor = GlobalRumMonitor.get()
                rum = monitor
                if (reportsFirstFrame) {
                    firstFrameTracker.report { timestampNs ->
                        monitor._getInternal()?.reportAppDisplayInitialized(timestampNs)
                    }
                }
                previousConfiguration = encodedConfig
            }
        } else if (previousConfiguration != encodedConfig) {
            // Maybe use DevLogger instead?
            Log.e(DATADOG_FLUTTER_TAG, MESSAGE_INVALID_RUM_REINITIALIZATION)
        }

        result.success(null)
    }

    private fun deinitialize(call: MethodCall, result: Result) {
        previousConfiguration = null
        rum = null

        result.success(null)
    }

    private fun getCurrentSessionId(call: MethodCall, result: MethodChannel.Result) {
        rum?.let {
            it.getCurrentSessionId { sessionId ->
                result.success(sessionId)
            }
        }
    }

    private fun mapTelemetryConfiguration(
        event: TelemetryConfigurationEvent
    ): TelemetryConfigurationEvent {
        telemetryOverrides?.let {
            event.telemetry.configuration.trackViewsManually = it.trackViewsManually
            event.telemetry.configuration.trackInteractions = it.trackInteractions
            event.telemetry.configuration.trackErrors = it.trackErrors
            event.telemetry.configuration.trackNetworkRequests = it.trackNetworkRequests
            event.telemetry.configuration.trackNativeViews = it.trackNativeViews
            event.telemetry.configuration.trackCrossPlatformLongTasks =
                it.trackCrossPlatformLongTasks
            event.telemetry.configuration.trackFlutterPerformance =
                it.trackFlutterPerformance
            event.telemetry.configuration.dartVersion = it.dartVersion
            it.trackResourceHeaders?.let { value ->
                event.telemetry.configuration.trackResourceHeaders =
                    TelemetryConfigurationEvent.TrackResourceHeaders.fromJson(value)
            }
        }

        return event
    }

    private fun attachEventMappers(
        config: Map<String, Any?>,
        configBuilder: RumConfiguration.Builder
    ): RumConfiguration.Builder {
        return eventMapper.attachMappers(config, configBuilder)
    }

    private fun startView(call: MethodCall, result: Result) {
        val key = call.argument<String>(PARAM_KEY)
        val name = call.argument<String>(PARAM_NAME)
        val attributes = call.argument<Map<String, Any?>>(PARAM_ATTRIBUTES)
        if (key != null && name != null && attributes != null) {
            rum?.startView(key, name, attributes)
            result.success(null)
        } else {
            result.missingParameter(call.method)
        }
    }

    private fun stopView(call: MethodCall, result: Result) {
        val key = call.argument<String>(PARAM_KEY)
        val attributes = call.argument<Map<String, Any?>>(PARAM_ATTRIBUTES)
        if (key != null && attributes != null) {
            rum?.stopView(key, attributes)
            result.success(null)
        } else {
            result.missingParameter(call.method)
        }
    }

    private fun addTiming(call: MethodCall, result: Result) {
        val name = call.argument<String>(PARAM_NAME)
        if (name != null) {
            rum?.addTiming(name)
            result.success(null)
        } else {
            result.missingParameter(call.method)
        }
    }

    private fun addViewLoadingTime(call: MethodCall, result: Result) {
        val overwrite = call.argument<Boolean>(PARAM_OVERWRITE)
        if (overwrite != null) {
            rum?.addViewLoadingTime(overwrite)
            result.success(null)
        } else {
            result.missingParameter(call.method)
        }
    }

    private fun startResource(call: MethodCall, result: Result) {
        val key = call.argument<String>(PARAM_KEY)
        val url = call.argument<String>(PARAM_URL)
        val method = call.argument<String>(PARAM_HTTP_METHOD)
        val attributes = call.argument<Map<String, Any?>>(PARAM_ATTRIBUTES)

        @Suppress("ComplexCondition")
        if (key != null && url != null && method != null && attributes != null) {
            val httpMethod = parseRumHttpMethod(method)
            rum?.startResource(key, httpMethod, url, attributes)
            result.success(null)
        } else {
            result.missingParameter(call.method)
        }
    }

    private fun stopResource(call: MethodCall, result: Result) {
        val key = call.argument<String>(PARAM_KEY)
        val kindString = call.argument<String>(PARAM_KIND)
        val attributes = call.argument<Map<String, Any?>>(PARAM_ATTRIBUTES)
        val statusCode = call.argument<Number>(PARAM_STATUS_CODE)
        val size = call.argument<Number>(PARAM_SIZE)
        if (key != null && kindString != null && attributes != null) {
            val kind = parseRumResourceKind(kindString)
            rum?.stopResource(
                key,
                statusCode?.toInt(),
                size?.toLong(),
                kind,
                attributes
            )
            result.success(null)
        } else {
            result.missingParameter(call.method)
        }
    }

    @Suppress("ComplexCondition")
    private fun stopResourceWithError(call: MethodCall, result: Result) {
        val key = call.argument<String>(PARAM_KEY)
        val message = call.argument<String>(PARAM_MESSAGE)
        val errorType = call.argument<String>(PARAM_TYPE)
        val attributes = call.argument<Map<String, Any?>>(PARAM_ATTRIBUTES)
        if (key != null && message != null && errorType != null && attributes != null) {
            rum?.stopResourceWithError(
                key,
                null,
                message,
                RumErrorSource.NETWORK,
                "",
                errorType,
                attributes
            )
            result.success(null)
        } else {
            result.missingParameter(call.method)
        }
    }

    private fun addError(call: MethodCall, result: Result) {
        val message = call.argument<String>(PARAM_MESSAGE)
        val sourceString = call.argument<String>(PARAM_SOURCE)
        val attributes = call.argument<Map<String, Any?>>(PARAM_ATTRIBUTES)
        val stackTrace = call.argument<String>(PARAM_STACK_TRACE)
        val errorType = call.argument<String>(PARAM_ERROR_TYPE)
        if (message != null && sourceString != null && attributes != null) {
            var fullAttributes = attributes
            if (errorType != null) {
                fullAttributes = attributes + Pair(
                    RumAttributes.INTERNAL_ERROR_TYPE,
                    errorType
                )
            }
            val source = parseRumErrorSource(sourceString)
            rum?.addErrorWithStacktrace(message, source, stackTrace, fullAttributes)
            result.success(null)
        } else {
            result.missingParameter(call.method)
        }
    }

    private fun addAction(call: MethodCall, result: Result) {
        val typeString = call.argument<String>(PARAM_TYPE)
        val name = call.argument<String>(PARAM_NAME)
        val attributes = call.argument<Map<String, Any?>>(PARAM_ATTRIBUTES)
        if (typeString != null && name != null && attributes != null) {
            val actionType = parseRumActionType(typeString)
            rum?.addAction(actionType, name, attributes)
            result.success(null)
        } else {
            result.missingParameter(call.method)
        }
    }

    private fun startAction(call: MethodCall, result: Result) {
        val typeString = call.argument<String>(PARAM_TYPE)
        val name = call.argument<String>(PARAM_NAME)
        val attributes = call.argument<Map<String, Any?>>(PARAM_ATTRIBUTES)
        if (typeString != null && name != null && attributes != null) {
            val actionType = parseRumActionType(typeString)
            rum?.startAction(actionType, name, attributes)
            result.success(null)
        } else {
            result.missingParameter(call.method)
        }
    }

    private fun stopAction(call: MethodCall, result: Result) {
        val typeString = call.argument<String>(PARAM_TYPE)
        val name = call.argument<String>(PARAM_NAME)
        val attributes = call.argument<Map<String, Any?>>(PARAM_ATTRIBUTES)
        if (typeString != null && name != null && attributes != null) {
            val actionType = parseRumActionType(typeString)
            rum?.stopAction(actionType, name, attributes)
            result.success(null)
        } else {
            result.missingParameter(call.method)
        }
    }

    private fun addAttribute(call: MethodCall, result: Result) {
        val key = call.argument<String>(PARAM_KEY)
        val value = call.argument<Any>(PARAM_VALUE)
        if (key != null && value != null) {
            rum?.addAttribute(key, value)
            result.success(null)
        } else {
            result.missingParameter(call.method)
        }
    }

    private fun removeAttribute(call: MethodCall, result: Result) {
        val key = call.argument<String>(PARAM_KEY)
        if (key != null) {
            rum?.removeAttribute(key)
            result.success(null)
        } else {
            result.missingParameter(call.method)
        }
    }

    private fun addViewAttributes(call: MethodCall, result: Result) {
        val attributes = call.argument<Map<String, Any?>>(PARAM_ATTRIBUTES)
        if (attributes != null) {
            rum?.addViewAttributes(attributes)
            result.success(null)
        } else {
            result.missingParameter(call.method)
        }
    }

    private fun removeViewAttributes(call: MethodCall, result: Result) {
        val keys = call.argument<List<String>>(PARAM_KEYS)
        if (keys != null) {
            rum?.removeViewAttributes(keys)
            result.success(null)
        } else {
            result.missingParameter(call.method)
        }
    }

    private fun reportLongTask(call: MethodCall, result: Result) {
        val at = call.argument<Number>(PARAM_AT)
        val duration = call.argument<Number>(PARAM_DURATION)
        if (at != null && duration != null) {
            // Duration is in ms, convert to ns
            val durationNs = TimeUnit.MILLISECONDS.toNanos(duration.toLong())
            rum?._getInternal()?.addLongTask(durationNs, "")
            result.success(null)
        } else {
            result.missingParameter(call.method)
        }
    }

    private fun updatePerformanceMetrics(call: MethodCall, result: Result) {
        val buildTimes = call.argument<List<Double>>(PARAM_BUILD_TIMES)
        val rasterTimes = call.argument<List<Double>>(PARAM_RASTER_TIMES)
        if (buildTimes != null && rasterTimes != null) {
            buildTimes.forEach {
                rum?._getInternal()?.updatePerformanceMetric(
                    RumPerformanceMetric.FLUTTER_BUILD_TIME,
                    it
                )
            }
            rasterTimes.forEach {
                rum?._getInternal()?.updatePerformanceMetric(
                    RumPerformanceMetric.FLUTTER_RASTER_TIME,
                    it
                )
            }
            result.success(null)
        } else {
            result.missingParameter(call.method)
        }
    }

    private fun addFeatureFlagEvaluation(call: MethodCall, result: Result) {
        val name = call.argument<String>(PARAM_NAME)
        val value = call.argument<Any>(PARAM_VALUE)
        if (name != null && value != null) {
            rum?.addFeatureFlagEvaluation(name, value)
            result.success(null)
        } else {
            result.missingParameter(call.method)
        }
    }

    private fun startOperation(call: MethodCall, result: Result) {
        val name = call.argument<String>(PARAM_NAME)
        val operationName = call.argument<String>(PARAM_OPERATION_KEY)
        val attributes = call.argument<Map<String, Any?>>(PARAM_ATTRIBUTES)
        if (name != null && attributes != null) {
            rum?.startOperation(name, operationName, attributes = attributes)
            result.success(null)
        } else {
            result.missingParameter(call.method)
        }
    }

    private fun succeedOperation(call: MethodCall, result: Result) {
        val name = call.argument<String>(PARAM_NAME)
        val operationName = call.argument<String>(PARAM_OPERATION_KEY)
        val attributes = call.argument<Map<String, Any?>>(PARAM_ATTRIBUTES)
        if (name != null && attributes != null) {
            rum?.succeedOperation(name, operationName, attributes)
            result.success(null)
        } else {
            result.missingParameter(call.method)
        }
    }

    private fun failOperation(call: MethodCall, result: Result) {
        val name = call.argument<String>(PARAM_NAME)
        val operationName = call.argument<String>(PARAM_OPERATION_KEY)
        val failureReasonStr = call.argument<String>(PARAM_FAILURE_REASON)
        val attributes = call.argument<Map<String, Any?>>(PARAM_ATTRIBUTES)
        if (name != null && failureReasonStr != null && attributes != null) {
            val failureReason = parseFailureReason(failureReasonStr)
            rum?.failOperation(name, operationName, failureReason, attributes)
            result.success(null)
        } else {
            result.missingParameter(call.method)
        }
    }

    private fun setInternalViewAttribute(call: MethodCall, result: Result) {
        val key = call.argument<String>(PARAM_KEY)
        var value = call.argument<Any>(PARAM_VALUE)
        if (key != null && value != null) {
            // TODO(RUM-9062): This is a bit of a hack. Flutter will provide int values if the value
            // fits in 32-bits, but we cast to Long in the Android SDK. We'll fix the issue in the Android
            // SDK and remove this cast another time.
            value = when (value) {
                is Int -> value.toLong()
                else -> value
            }
            rum?._getInternal()?.setInternalViewAttribute(key, value)
            result.success(null)
        } else {
            result.missingParameter(call.method)
        }
    }

    private fun stopSession(call: MethodCall, result: Result) {
        rum?.stopSession()
        result.success(null)
    }

    private fun reportAppFullyDisplayed(call: MethodCall, result: Result) {
        rum?.reportAppFullyDisplayed()
        result.success(null)
    }
}

object NoOpViewTrackingStrategy : ViewTrackingStrategy {
    override fun register(sdkCore: SdkCore, context: Context) {
        // Nop
    }

    override fun unregister(context: Context?) {
        // Nop
    }
}

@OptIn(ExperimentalRumApi::class)
@Suppress("ComplexMethod")
fun RumConfiguration.Builder.withEncoded(encoded: Map<String, Any?>): RumConfiguration.Builder {
    var builder = this

    (encoded["sessionSampleRate"] as? Number)?.let {
        builder = builder.setSessionSampleRate(it.toFloat())
    }
    (encoded["longTaskThreshold"] as? Number)?.let {
        builder = builder.trackLongTasks((it.toFloat() * 1000).toLong())
    }
    (encoded["trackFrustrations"] as? Boolean)?.let {
        builder = builder.trackFrustrations(it)
    }
    (encoded["trackNonFatalAnrs"] as? Boolean)?.let {
        builder = builder.trackNonFatalAnrs(it)
    }
    (encoded["trackAnonymousUser"] as? Boolean)?.let {
        builder = builder.trackAnonymousUser(it)
    }
    (encoded["trackBackgroundEvents"] as? Boolean)?.let {
        builder = builder.trackBackgroundEvents(it)
    }
    (encoded["initialResourceThreshold"] as? Number)?.let {
        val milliseconds = it.toDouble().seconds.inWholeMilliseconds
        builder = builder.setInitialResourceIdentifier(
            TimeBasedInitialResourceIdentifier(milliseconds)
        )
    }
    (encoded["customEndpoint"] as? String)?.let {
        builder = builder.useCustomEndpoint(it)
    }
    (encoded["vitalsUpdateFrequency"] as? String)?.let {
        val frequency = parseVitalsFrequency(it)
        builder = builder.setVitalsUpdateFrequency(frequency)
    }
    (encoded["telemetrySampleRate"] as? Number)?.let {
        builder = builder.setTelemetrySampleRate(it.toFloat())
    }
    (encoded["additionalConfig"] as? Map<String, Any>)?.let {
        builder = _RumInternalProxy.setAdditionalConfiguration(builder, it)
    }
    (encoded["timeseries"] as? Map<*, *>)?.let { timeseries ->
        val collectTypesArg = timeseries["collectTypes"] as? List<*>
        val timeseriesConfiguration = if (collectTypesArg != null) {
            val types = collectTypesArg.mapNotNull { (it as? String)?.let { type -> parseTimeseriesType(type) } }.toSet()
            TimeseriesConfiguration(types)
        } else {
            TimeseriesConfiguration.DEFAULT
        }
        builder = builder.setTimeseriesConfiguration(timeseriesConfiguration)
    }

    return builder
}

fun parseRumHttpMethod(value: String): RumResourceMethod {
    return when (value) {
        "RumHttpMethod.get" -> RumResourceMethod.GET
        "RumHttpMethod.post" -> RumResourceMethod.POST
        "RumHttpMethod.head" -> RumResourceMethod.HEAD
        "RumHttpMethod.put" -> RumResourceMethod.PUT
        "RumHttpMethod.delete" -> RumResourceMethod.DELETE
        "RumHttpMethod.patch" -> RumResourceMethod.PATCH
        "RumHttpMethod.trace" -> RumResourceMethod.TRACE
        "RumHttpMethod.options" -> RumResourceMethod.OPTIONS
        "RumHttpMethod.connect" -> RumResourceMethod.CONNECT
        else -> RumResourceMethod.GET
    }
}

fun parseRumResourceKind(value: String): RumResourceKind {
    return when (value) {
        "RumResourceType.document" -> RumResourceKind.DOCUMENT
        "RumResourceType.image" -> RumResourceKind.IMAGE
        "RumResourceType.xhr" -> RumResourceKind.XHR
        "RumResourceType.beacon" -> RumResourceKind.BEACON
        "RumResourceType.css" -> RumResourceKind.CSS
        "RumResourceType.fetch" -> RumResourceKind.FETCH
        "RumResourceType.font" -> RumResourceKind.FONT
        "RumResourceType.js" -> RumResourceKind.JS
        "RumResourceType.media" -> RumResourceKind.MEDIA
        "RumResourceType.native" -> RumResourceKind.NATIVE
        else -> RumResourceKind.OTHER
    }
}

fun parseRumErrorSource(value: String): RumErrorSource {
    return when (value) {
        "RumErrorSource.source" -> RumErrorSource.SOURCE
        "RumErrorSource.network" -> RumErrorSource.NETWORK
        "RumErrorSource.webview" -> RumErrorSource.WEBVIEW
        "RumErrorSource.console" -> RumErrorSource.CONSOLE
        "RumErrorSource.custom" -> RumErrorSource.SOURCE
        else -> RumErrorSource.SOURCE
    }
}

fun parseRumActionType(value: String): RumActionType {
    return when (value) {
        "RumActionType.tap" -> RumActionType.TAP
        "RumActionType.scroll" -> RumActionType.SCROLL
        "RumActionType.swipe" -> RumActionType.SWIPE
        "RumActionType.custom" -> RumActionType.CUSTOM
        else -> RumActionType.CUSTOM
    }
}

fun parseFailureReason(value: String): FailureReason {
    return when (value) {
        "RumOperationFailureReason.error" -> FailureReason.ERROR
        "RumOperationFailureReason.abandoned" -> FailureReason.ABANDONED
        "RumOperationFailureReason.other" -> FailureReason.OTHER
        else -> FailureReason.OTHER
    }
}

internal fun parseBatchSize(batchSize: String): BatchSize {
    return when (batchSize) {
        "BatchSize.small" -> BatchSize.SMALL
        "BatchSize.medium" -> BatchSize.MEDIUM
        "BatchSize.large" -> BatchSize.LARGE
        else -> BatchSize.MEDIUM
    }
}

internal fun parseUploadFrequency(uploadFrequency: String): UploadFrequency {
    return when (uploadFrequency) {
        "UploadFrequency.frequent" -> UploadFrequency.FREQUENT
        "UploadFrequency.average" -> UploadFrequency.AVERAGE
        "UploadFrequency.rare" -> UploadFrequency.RARE
        else -> UploadFrequency.AVERAGE
    }
}

internal fun parseVitalsFrequency(vitalsFrequency: String): VitalsUpdateFrequency {
    return when (vitalsFrequency) {
        "VitalsFrequency.frequent" -> VitalsUpdateFrequency.FREQUENT
        "VitalsFrequency.average" -> VitalsUpdateFrequency.AVERAGE
        "VitalsFrequency.rare" -> VitalsUpdateFrequency.RARE
        "VitalsFrequency.never" -> VitalsUpdateFrequency.NEVER
        else -> VitalsUpdateFrequency.AVERAGE
    }
}

internal fun parseTimeseriesType(timeseriesType: String): TimeseriesType? {
    return when (timeseriesType) {
        "TimeseriesType.memory" -> TimeseriesType.MEMORY
        "TimeseriesType.cpu" -> TimeseriesType.CPU
        else -> null
    }
}

internal const val MESSAGE_INVALID_RUM_REINITIALIZATION =
    "🔥 Re-enabling the Datadog RUM with different options is not supported, even after a" +
        " hot restart. Cold restart your application to change your current configuration."
