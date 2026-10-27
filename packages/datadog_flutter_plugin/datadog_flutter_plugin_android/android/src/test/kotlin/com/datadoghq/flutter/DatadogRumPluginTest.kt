/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2016-Present Datadog, Inc.
 */
package com.datadoghq.flutter

import android.util.Log
import assertk.assertThat
import assertk.assertions.isEqualTo
import assertk.assertions.isNotNull
import assertk.assertions.isNull
import com.datadog.android.Datadog
import com.datadog.android.api.feature.Feature
import com.datadog.android.api.feature.FeatureSdkCore
import com.datadog.android.rum.ExperimentalRumApi
import com.datadog.android.rum.GlobalRumMonitor
import com.datadog.android.rum.Rum
import com.datadog.android.rum.RumActionType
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
import com.datadog.android.rum.operations.OperationOptions
import com.datadog.android.rum.timeseries.TimeseriesConfiguration
import com.datadog.android.rum.timeseries.TimeseriesType
import fr.xgouchet.elmyr.Forge
import fr.xgouchet.elmyr.annotation.BoolForgery
import fr.xgouchet.elmyr.annotation.FloatForgery
import fr.xgouchet.elmyr.annotation.IntForgery
import fr.xgouchet.elmyr.annotation.LongForgery
import fr.xgouchet.elmyr.annotation.StringForgery
import fr.xgouchet.elmyr.junit5.ForgeExtension
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.mockk.Called
import io.mockk.every
import io.mockk.mockk
import io.mockk.mockkStatic
import io.mockk.unmockkStatic
import io.mockk.verify
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.extension.ExtendWith
import org.mockito.kotlin.mock
import java.util.concurrent.TimeUnit
import kotlin.time.Duration.Companion.seconds

@ExtendWith(ForgeExtension::class)
@OptIn(ExperimentalRumApi::class)
@Suppress("LargeClass")
class DatadogRumPluginTest {
    private lateinit var plugin: DatadogRumPlugin
    private lateinit var mockMonitor: MockableRumMonitor

    @BeforeEach
    fun beforeEach() {
        mockMonitor = mockk(relaxed = true)
        plugin = DatadogRumPlugin()
        plugin.rum = mockMonitor
    }

    @AfterEach
    fun afterEach() {
        Datadog.stopInstance()
        DatadogRumPlugin.resetConfig()
        unmockkStatic(Log::class)
        unmockkStatic(Rum::class)
        unmockkStatic(GlobalRumMonitor::class)
    }

    @Test
    fun `M parse all VitalsFrequency W parseVitalsFrequency`() {
        val never = parseVitalsFrequency("VitalsFrequency.never")
        val rare = parseVitalsFrequency("VitalsFrequency.rare")
        val average = parseVitalsFrequency("VitalsFrequency.average")
        val frequent = parseVitalsFrequency("VitalsFrequency.frequent")
        val unknown = parseVitalsFrequency("unknown")

        assertThat(never).isEqualTo(VitalsUpdateFrequency.NEVER)
        assertThat(rare).isEqualTo(VitalsUpdateFrequency.RARE)
        assertThat(average).isEqualTo(VitalsUpdateFrequency.AVERAGE)
        assertThat(frequent).isEqualTo(VitalsUpdateFrequency.FREQUENT)
        assertThat(unknown).isEqualTo(VitalsUpdateFrequency.AVERAGE)
    }

    @Test
    fun `M convert all http methods W parseRumHttpMethod`() {
        val get = parseRumHttpMethod("RumHttpMethod.get")
        val post = parseRumHttpMethod("RumHttpMethod.post")
        val head = parseRumHttpMethod("RumHttpMethod.head")
        val put = parseRumHttpMethod("RumHttpMethod.put")
        val delete = parseRumHttpMethod("RumHttpMethod.delete")
        val patch = parseRumHttpMethod("RumHttpMethod.patch")
        val trace = parseRumHttpMethod("RumHttpMethod.trace")
        val options = parseRumHttpMethod("RumHttpMethod.options")
        val connect = parseRumHttpMethod("RumHttpMethod.connect")
        val unknown = parseRumHttpMethod("unknown")

        assertThat(get).isEqualTo(RumResourceMethod.GET)
        assertThat(post).isEqualTo(RumResourceMethod.POST)
        assertThat(head).isEqualTo(RumResourceMethod.HEAD)
        assertThat(put).isEqualTo(RumResourceMethod.PUT)
        assertThat(delete).isEqualTo(RumResourceMethod.DELETE)
        assertThat(patch).isEqualTo(RumResourceMethod.PATCH)
        assertThat(trace).isEqualTo(RumResourceMethod.TRACE)
        assertThat(options).isEqualTo(RumResourceMethod.OPTIONS)
        assertThat(connect).isEqualTo(RumResourceMethod.CONNECT)
        assertThat(unknown).isEqualTo(RumResourceMethod.GET)
    }

    @Test
    fun `M convert all resource kinds W parseRumResourceKind`() {
        val document = parseRumResourceKind("RumResourceType.document")
        val image = parseRumResourceKind("RumResourceType.image")
        val xhr = parseRumResourceKind("RumResourceType.xhr")
        val beacon = parseRumResourceKind("RumResourceType.beacon")
        val css = parseRumResourceKind("RumResourceType.css")
        val fetch = parseRumResourceKind("RumResourceType.fetch")
        val font = parseRumResourceKind("RumResourceType.font")
        val js = parseRumResourceKind("RumResourceType.js")
        val media = parseRumResourceKind("RumResourceType.media")
        val other = parseRumResourceKind("RumResourceType.other")
        val native = parseRumResourceKind("RumResourceType.native")
        val unknown = parseRumResourceKind("unknownType")

        assertThat(document).isEqualTo(RumResourceKind.DOCUMENT)
        assertThat(image).isEqualTo(RumResourceKind.IMAGE)
        assertThat(xhr).isEqualTo(RumResourceKind.XHR)
        assertThat(beacon).isEqualTo(RumResourceKind.BEACON)
        assertThat(css).isEqualTo(RumResourceKind.CSS)
        assertThat(fetch).isEqualTo(RumResourceKind.FETCH)
        assertThat(font).isEqualTo(RumResourceKind.FONT)
        assertThat(js).isEqualTo(RumResourceKind.JS)
        assertThat(media).isEqualTo(RumResourceKind.MEDIA)
        assertThat(other).isEqualTo(RumResourceKind.OTHER)
        assertThat(native).isEqualTo(RumResourceKind.NATIVE)
        assertThat(unknown).isEqualTo(RumResourceKind.OTHER)
    }

    @Test
    fun `M convert all error sources W parseRumErrorSource`() {
        val source = parseRumErrorSource("RumErrorSource.source")
        val network = parseRumErrorSource("RumErrorSource.network")
        val webview = parseRumErrorSource("RumErrorSource.webview")
        val console = parseRumErrorSource("RumErrorSource.console")
        val custom = parseRumErrorSource("RumErrorSource.custom")
        val unknown = parseRumErrorSource("unknown")

        assertThat(source).isEqualTo(RumErrorSource.SOURCE)
        assertThat(network).isEqualTo(RumErrorSource.NETWORK)
        assertThat(webview).isEqualTo(RumErrorSource.WEBVIEW)
        assertThat(console).isEqualTo(RumErrorSource.CONSOLE)
        assertThat(custom).isEqualTo(RumErrorSource.SOURCE)
        assertThat(unknown).isEqualTo(RumErrorSource.SOURCE)
    }

    @Test
    fun `M convert all action types W parseRumActionType`() {
        val tap = parseRumActionType(("RumActionType.tap"))
        val scroll = parseRumActionType("RumActionType.scroll")
        val swipe = parseRumActionType("RumActionType.swipe")
        val custom = parseRumActionType("RumActionType.custom")
        val unknown = parseRumActionType("unknown")

        assertThat(tap).isEqualTo(RumActionType.TAP)
        assertThat(scroll).isEqualTo(RumActionType.SCROLL)
        assertThat(swipe).isEqualTo(RumActionType.SWIPE)
        assertThat(custom).isEqualTo(RumActionType.CUSTOM)
        assertThat(unknown).isEqualTo(RumActionType.CUSTOM)
    }

    @Test
    fun `M convert all failure reasons W parseFailureReason`() {
        val error = parseFailureReason("RumOperationFailureReason.error")
        val abandoned = parseFailureReason("RumOperationFailureReason.abandoned")
        val other = parseFailureReason("RumOperationFailureReason.other")
        val unknown = parseFailureReason("unknown")

        assertThat(error).isEqualTo(FailureReason.ERROR)
        assertThat(abandoned).isEqualTo(FailureReason.ABANDONED)
        assertThat(other).isEqualTo(FailureReason.OTHER)
        assertThat(unknown).isEqualTo(FailureReason.OTHER)
    }

    @Suppress("LongParameterList")
    @Test
    fun `M decode configuration W withEncoded is called`(
        @FloatForgery(min = 0.0f, max = 100.0f) sessionSampleRate: Float,
        @FloatForgery(min = 0.1f, max = 5.0f) longTaskThreshold: Float,
        @FloatForgery(min = 0.1f, max = 4.0f) initialResourceThreshold: Float,
        @BoolForgery trackFrustration: Boolean,
        @StringForgery endpoint: String,
        @FloatForgery(min = 0.0f, max = 100.0f) telemetrySampleRate: Float,
        forge: Forge
    ) {
        // GIVEN
        val trackNonFatalAnrs = forge.aNullable { forge.aBool() }
        val trackAnonymousUser = forge.aBool()
        val trackBackgroundEvents = forge.aBool()
        val attributes = forge.exhaustiveAttributes()
        val configArg = mapOf(
            "sessionSampleRate" to sessionSampleRate,
            "longTaskThreshold" to longTaskThreshold,
            "trackFrustrations" to trackFrustration,
            "trackNonFatalAnrs" to trackNonFatalAnrs,
            "trackAnonymousUser" to trackAnonymousUser,
            "trackBackgroundEvents" to trackBackgroundEvents,
            "initialResourceThreshold" to initialResourceThreshold,
            "customEndpoint" to endpoint,
            "vitalsUpdateFrequency" to "VitalsFrequency.frequent",
            "telemetrySampleRate" to telemetrySampleRate,
            "additionalConfig" to attributes
        )

        // WHEN
        val config = RumConfiguration.Builder(forge.aString())
            .withEncoded(configArg)
            .build()

        // THEN
        val featureConfiguration = config.getRequiredPrivate("featureConfiguration")
        assertThat(featureConfiguration.getPrivate("sampleRate")).isEqualTo(sessionSampleRate)
        assertThat(featureConfiguration.getPrivate("trackFrustrations")).isEqualTo(trackFrustration)
        if (trackNonFatalAnrs != null) {
            assertThat(featureConfiguration.getPrivate("trackNonFatalAnrs")).isEqualTo(trackNonFatalAnrs)
        } else {
            // If null, default shouldn't be changed. Tests are run on a version that enables ANR tracking by default
            assertThat(featureConfiguration.getPrivate("trackNonFatalAnrs")).isEqualTo(true)
        }
        assertThat(featureConfiguration.getPrivate("trackAnonymousUser")).isEqualTo(trackAnonymousUser)
        assertThat(featureConfiguration.getPrivate("backgroundEventTracking")).isEqualTo(trackBackgroundEvents)
        val initialResourceIdentifier = featureConfiguration.getPrivate("initialResourceIdentifier") as? TimeBasedInitialResourceIdentifier
        assertThat(initialResourceIdentifier).isNotNull()
        // The threshold is converted to configured in milliseconds, but held in nanoseconds.
        val millisecondThreshold = initialResourceThreshold.toDouble().seconds.inWholeMilliseconds
        assertThat(initialResourceIdentifier?.getPrivate("timeThresholdInNanoSeconds"))
            .isEqualTo(TimeUnit.MILLISECONDS.toNanos(millisecondThreshold))
        assertThat(featureConfiguration.getPrivate("customEndpointUrl")).isEqualTo(endpoint)
        assertThat(featureConfiguration.getPrivate("vitalsMonitorUpdateFrequency"))
            .isEqualTo(VitalsUpdateFrequency.FREQUENT)
        assertThat(featureConfiguration.getPrivate("additionalConfig")).isEqualTo(attributes)
    }

    @Test
    fun `M decode timeseries configuration W withEncoded is called { collectTypes }`(
        forge: Forge
    ) {
        // GIVEN
        val configArg = mapOf(
            "timeseries" to mapOf(
                "collectTypes" to listOf("TimeseriesType.memory", "TimeseriesType.cpu")
            )
        )

        // WHEN
        val config = RumConfiguration.Builder(forge.aString())
            .withEncoded(configArg)
            .build()

        // THEN
        val featureConfiguration = config.getRequiredPrivate("featureConfiguration")
        val timeseriesConfiguration = featureConfiguration
            .getPrivate("timeseriesConfiguration") as? TimeseriesConfiguration
        assertThat(timeseriesConfiguration).isNotNull()
        assertThat(timeseriesConfiguration?.getPrivate("collectTypes"))
            .isEqualTo(setOf(TimeseriesType.MEMORY, TimeseriesType.CPU))
    }

    @Test
    fun `M decode timeseries configuration W withEncoded is called { single collectType }`(
        forge: Forge
    ) {
        // GIVEN
        val configArg = mapOf(
            "timeseries" to mapOf(
                "collectTypes" to listOf("TimeseriesType.memory")
            )
        )

        // WHEN
        val config = RumConfiguration.Builder(forge.aString())
            .withEncoded(configArg)
            .build()

        // THEN
        val featureConfiguration = config.getRequiredPrivate("featureConfiguration")
        val timeseriesConfiguration = featureConfiguration
            .getPrivate("timeseriesConfiguration") as? TimeseriesConfiguration
        assertThat(timeseriesConfiguration).isNotNull()
        assertThat(timeseriesConfiguration?.getPrivate("collectTypes"))
            .isEqualTo(setOf(TimeseriesType.MEMORY))
    }

    @Test
    fun `M decode timeseries configuration W withEncoded is called { no collectTypes }`(
        forge: Forge
    ) {
        // GIVEN
        val configArg = mapOf(
            "timeseries" to emptyMap<String, Any?>()
        )

        // WHEN
        val config = RumConfiguration.Builder(forge.aString())
            .withEncoded(configArg)
            .build()

        // THEN
        val featureConfiguration = config.getRequiredPrivate("featureConfiguration")
        val timeseriesConfiguration = featureConfiguration
            .getPrivate("timeseriesConfiguration") as? TimeseriesConfiguration
        assertThat(timeseriesConfiguration).isNotNull()
        assertThat(timeseriesConfiguration?.getPrivate("collectTypes"))
            .isEqualTo(TimeseriesType.entries.toSet())
    }

    @Test
    fun `M leave timeseries configuration unset W withEncoded is called { no timeseries key }`(
        forge: Forge
    ) {
        // GIVEN
        val configArg = emptyMap<String, Any?>()

        // WHEN
        val config = RumConfiguration.Builder(forge.aString())
            .withEncoded(configArg)
            .build()

        // THEN
        val featureConfiguration = config.getRequiredPrivate("featureConfiguration")
        val timeseriesConfiguration = featureConfiguration.getPrivate("timeseriesConfiguration")
        assertThat(timeseriesConfiguration).isNull()
    }

    @Test
    fun `M return invalidOperation W method called { !enabled }`() {
        //GIVEN
        mockkStatic(GlobalRumMonitor::class)
        every { GlobalRumMonitor.isRegistered(any()) } returns false

        val plugin = DatadogRumPlugin()
        val call = MethodCall(
            "startView",
            mapOf(
                "key" to "fake_key",
                "name" to "FakeName",
                "attributes" to mapOf<String, Any?>()
            )
        )
        val mockResult = mockk<MethodChannel.Result>()
        every { mockResult.invalidOperation(any()) } returns Unit

        // WHEN
        plugin.onMethodCall(call, mockResult)

        // THEN
        verify { mockResult.invalidOperation(any()) }
    }

    @Test
    fun `M call Rum enable with correct config W method channel sends enable`(
        forge: Forge
    ) {
        // GIVEN
        mockRumEnable()
        val applicationId = forge.aString()
        val config = mapOf(
            "applicationId" to applicationId,
            "trackFrustrations" to true,
            "vitalsUpdateFrequency" to "VitalsFrequency.frequent",
            "telemetrySampleRate" to 100.0f,
        )
        val methodCall = MethodCall(
            "enable",
            mapOf(
                "configuration" to config
            )
        )

        // WHEN
        val mockResult = mock<MethodChannel.Result>()
        plugin.onMethodCall(methodCall, mockResult)

        // THEN
        verify {
            // Would like to check the specific configuration, but there are too many
            // internal variables
            Rum.enable(any())
        }
    }

    @Test
    fun `M publish the trace sample rate W method channel sends enable`(
        forge: Forge
    ) {
        // GIVEN
        mockRumEnable()
        val mockCore = mockk<FeatureSdkCore>(relaxed = true)
        every { mockCore.getFeature(Feature.TRACING_FEATURE_NAME) } returns null
        mockkStatic(Datadog::class)
        every { Datadog.getInstance() } returns mockCore
        val methodCall = MethodCall(
            "enable",
            mapOf(
                "configuration" to mapOf(
                    "applicationId" to forge.aString(),
                    "traceSampleRate" to 37.0
                )
            )
        )

        // WHEN
        plugin.onMethodCall(methodCall, mock<MethodChannel.Result>())

        // THEN
        try {
            verify { mockCore.registerFeature(match { it is TracingContextFeature }) }
            verify { mockCore.updateFeatureContext(Feature.TRACING_FEATURE_NAME, true, any()) }
        } finally {
            unmockkStatic(Datadog::class)
        }
    }

    @Test
    fun `M not issue warning W enable called with same configuration`(
        forge: Forge
    ) {
        // GIVEN
        mockRumEnable()
        mockkStatic(Log::class)
        Datadog.setVerbosity(Log.INFO)

        val applicationId = forge.aString()
        val config = mapOf(
            "applicationId" to applicationId,
            "trackFrustrations" to true,
            "vitalsUpdateFrequency" to "VitalsFrequency.frequent",
            "telemetrySampleRate" to 100.0f,
        )
        val methodCall = MethodCall(
            "enable",
            mapOf(
                "configuration" to config
            )
        )
        val mockResult = mock<MethodChannel.Result>()
        plugin.onMethodCall(methodCall, mockResult)

        // WHEN
        val methodCallB = MethodCall(
            "initialize",
            mapOf(
                "configuration" to config
            )
        )
        val mockResultB = mock<MethodChannel.Result>()
        plugin.onMethodCall(methodCallB, mockResultB)

        // THEN
        verify(exactly = 0) {
            Log.println(any(), eq(DATADOG_FLUTTER_TAG), any())
        }
    }

    @Test
    fun `M issue warning W enable called with different configuration`(
        forge: Forge
    ) {
        // GIVEN
        mockRumEnable()
        mockkStatic(Log::class)
        Datadog.setVerbosity(Log.INFO)

        val applicationId = forge.aString()
        val config = mapOf(
            "applicationId" to applicationId,
            "trackFrustrations" to true,
            "vitalsUpdateFrequency" to "VitalsFrequency.frequent",
            "telemetrySampleRate" to 100.0f,
        )
        val methodCall = MethodCall(
            "enable",
            mapOf(
                "configuration" to config
            )
        )
        val mockResult = mock<MethodChannel.Result>()
        plugin.onMethodCall(methodCall, mockResult)

        // WHEN
        val methodCallB = MethodCall(
            "enable",
            mapOf(
                "configuration" to mapOf(
                    "applicationId" to applicationId,
                    "trackFrustrations" to true,
                    "vitalsUpdateFrequency" to "VitalsFrequency.rare",
                    "telemetrySampleRate" to 25.0f,
                )
            )
        )
        val mockResultB = mock<MethodChannel.Result>()
        plugin.onMethodCall(methodCallB, mockResultB)

        // THEN
        verify(exactly = 1) {
            Log.e(DATADOG_FLUTTER_TAG, MESSAGE_INVALID_RUM_REINITIALIZATION)
        }
    }

    private fun mockRumEnable() {
        mockkStatic(Rum::class)
        every { Rum.enable(any()) } returns Unit
        mockkStatic(GlobalRumMonitor::class)
        every { GlobalRumMonitor.get() } returns mockMonitor
    }

    @Test
    fun `M call notImplemented W unknown method is called`(
        @StringForgery methodName: String,
        @StringForgery argName: String,
        @StringForgery argValue: String
    ) {
        // GIVEN
        val call = MethodCall(methodName, mapOf(argName to argValue))
        val mockResult = mockk<MethodChannel.Result>()
        every { mockResult.notImplemented() } returns Unit

        // WHEN
        plugin.onMethodCall(call, mockResult)

        // THEN
        verify { mockMonitor wasNot Called }
        verify { mockResult.notImplemented() }
    }

    @Test
    fun `M call monitor startView W startView is called`(
        @StringForgery viewKey: String,
        @StringForgery viewName: String,
        @StringForgery viewAttribute: String,
        @StringForgery attributeValue: String,
    ) {
        // GIVEN
        val attributes = mapOf<String, Any?>(
            viewAttribute to attributeValue
        )
        val call = MethodCall("startView", mapOf(
            "key" to viewKey,
            "name" to viewName,
            "attributes" to attributes
        ))
        val mockResult = mockk<MethodChannel.Result>()
        every { mockResult.success(any()) } returns Unit

        // WHEN
        plugin.onMethodCall(call, mockResult)

        // THEN
        verify { mockMonitor.startView(viewKey, viewName, attributes) }
        verify { mockResult.success(null) }
    }

    @Test
    fun `M report contract violation W bad parameter`(
        @StringForgery key: String,
        @IntForgery name: Int
    ) {
        // GIVEN
        val call = MethodCall("startView", mapOf(
            "key" to key,
            "name" to name,
            "attributes" to mapOf<String, Any?>()
        ))
        val mockResult = mockk<MethodChannel.Result>()
        every { mockResult.error(any(), any(), any()) } returns Unit

        // WHEN
        plugin.onMethodCall(call, mockResult)

        // THEN
        verify { mockResult.error(eq(DatadogSdkPlugin.CONTRACT_VIOLATION), any(), any()) }
    }

    @Test
    fun `M call monitor stopView W stopView is called`(
        @StringForgery viewKey: String,
        @StringForgery viewAttribute: String,
        @StringForgery attributeValue: String,
    ) {
        // GIVEN
        val attributes = mapOf<String, Any?>(
            viewAttribute to attributeValue
        )
        val call = MethodCall("stopView", mapOf(
            "key" to viewKey,
            "attributes" to attributes
        ))
        val mockResult = mockk<MethodChannel.Result>()
        every { mockResult.success(any()) } returns Unit

        // WHEN
        plugin.onMethodCall(call, mockResult)

        // THEN
        verify { mockMonitor.stopView(viewKey, attributes) }
        verify { mockResult.success(null) }
    }

    @Test
    fun `M call monitor addTiming W addTiming is called`(
        @StringForgery timingName: String,
    ) {
        // GIVEN
        val call = MethodCall("addTiming", mapOf(
            "name" to timingName
        ))
        val mockResult = mockk<MethodChannel.Result>()
        every { mockResult.success(any()) } returns Unit

        // WHEN
        plugin.onMethodCall(call, mockResult)

        // THEN
        verify { mockMonitor.addTiming(timingName) }
        verify { mockResult.success(null) }
    }

    @Test
    fun `M call monitor addAttribute W addAttribute is called`(
        @StringForgery key: String,
        @StringForgery value: String
    ) {
        // GIVEN
        val call = MethodCall("addAttribute", mapOf(
            "key" to key,
            "value" to value
        ))
        val mockResult = mockk<MethodChannel.Result>()
        every { mockResult.success(any()) } returns Unit

        // WHEN
        plugin.onMethodCall(call, mockResult)

        // THEN
        verify { mockMonitor.addAttribute(key, value) }
        verify { mockResult.success(null) }
    }

    @Test
    fun `M call monitor removeAttribute W removeAttribute is called`(
        @StringForgery key: String,
    ) {
        // GIVEN
        val call = MethodCall("removeAttribute", mapOf(
            "key" to key,
        ))
        val mockResult = mockk<MethodChannel.Result>()
        every { mockResult.success(any()) } returns Unit

        // WHEN
        plugin.onMethodCall(call, mockResult)

        // THEN
        verify { mockMonitor.removeAttribute(key) }
        verify { mockResult.success(null) }
    }

    @Test
    fun `M call monitor addViewAttributes W addViewAttributes is called`(
        @StringForgery key: String,
        @StringForgery value: String
    ) {
        // GIVEN
        val call = MethodCall("addViewAttributes", mapOf(
            "attributes" to mapOf(key to value)
        ))
        val mockResult = mockk<MethodChannel.Result>()
        every { mockResult.success(any()) } returns Unit

        // WHEN
        plugin.onMethodCall(call, mockResult)

        // THEN
        verify { mockMonitor.addViewAttributes(mapOf(key to value)) }
        verify { mockResult.success(null) }
    }

    @Test
    fun `M call monitor removeViewAttributes W removeViewAttributes is called`(
        @StringForgery key: String,
    ) {
        // GIVEN
        val call = MethodCall("removeViewAttributes", mapOf(
            "keys" to listOf(key),
        ))
        val mockResult = mockk<MethodChannel.Result>()
        every { mockResult.success(any()) } returns Unit

        // WHEN
        plugin.onMethodCall(call, mockResult)

        // THEN
        verify { mockMonitor.removeViewAttributes(listOf(key)) }
        verify { mockResult.success(null) }
    }

    @Test
    fun `M call monitor addViewLoadingTime W addViewLoadingTime is called`(
        @BoolForgery overwrite: Boolean
    ) {
        // GIVEN
        val call = MethodCall("addViewLoadingTime", mapOf(
            "overwrite" to overwrite
        ))
        val mockResult = mockk<MethodChannel.Result>()
        every { mockResult.success(any()) } returns Unit

        // WHEN
        plugin.onMethodCall(call, mockResult)

        // THEN
        verify { mockMonitor.addViewLoadingTime(overwrite) }
        verify { mockResult.success(null) }
    }

    @Test
    fun `M call monitor startResource W startResource is called`(
        @StringForgery resourceKey: String,
        @StringForgery url: String,
        @StringForgery attributeKey: String,
        @StringForgery attributeValue: String
    ) {
        // GIVEN
        val call = MethodCall("startResource", mapOf(
            "key" to resourceKey,
            "url" to url,
            "httpMethod" to "RumHttpMethod.get",
            "attributes" to mapOf(
                attributeKey to attributeValue
            )
        ))
        val mockResult = mockk<MethodChannel.Result>()
        every { mockResult.success(any()) } returns Unit

        // WHEN
        plugin.onMethodCall(call, mockResult)

        // THEN
        verify { mockMonitor.startResource(resourceKey, RumResourceMethod.GET,  url,
            mapOf(attributeKey to attributeValue)
        ) }
        verify { mockResult.success(null) }
    }

    @Test
    fun `M call monitor stopResource W stopResource is called`(
        @StringForgery resourceKey: String,
        @IntForgery statusCode: Int,
        @LongForgery size: Long,
        @StringForgery attributeKey: String,
        @StringForgery attributeValue: String
    ) {
        // GIVEN
        val call = MethodCall("stopResource", mapOf(
            "key" to resourceKey,
            "kind" to "RumResourceType.image",
            "statusCode" to statusCode,
            "size" to size,
            "attributes" to mapOf(
                attributeKey to attributeValue
            )
        ))
        val mockResult = mockk<MethodChannel.Result>()
        every { mockResult.success(any()) } returns Unit

        // WHEN
        plugin.onMethodCall(call, mockResult)

        // THEN
        verify { mockMonitor.stopResource(resourceKey, statusCode, size, RumResourceKind.IMAGE,
            mapOf(attributeKey to attributeValue)) }
        verify { mockResult.success(null) }
    }

    @Test
    fun `M call monitor stopResourceWithError W stopResourceWithError is called`(
        @StringForgery resourceKey: String,
        @StringForgery message: String,
        @StringForgery errorType: String,
        @StringForgery attributeKey: String,
        @StringForgery attributeValue: String
    ) {
        // GIVEN
        val call = MethodCall("stopResourceWithError", mapOf(
            "key" to resourceKey,
            "message" to message,
            "type" to errorType,
            "attributes" to mapOf(
                attributeKey to attributeValue
            )
        ))
        val mockResult = mockk<MethodChannel.Result>()
        every { mockResult.success(any()) } returns Unit

        // WHEN
        plugin.onMethodCall(call, mockResult)

        // THEN
        verify { mockMonitor.stopResourceWithError(eq(resourceKey), isNull(), eq(message),
            eq(RumErrorSource.NETWORK), eq(""), eq(errorType),
            eq(mapOf(attributeKey to attributeValue))) }
        verify { mockResult.success(null) }
    }

    @Test
    fun `M call monitor addError W addError is called`(
        @StringForgery message: String,
        @StringForgery stackTrace: String,
        @StringForgery errorType: String,
        @StringForgery attributeKey: String,
        @StringForgery attributeValue: String
    ) {
        // GIVEN
        val call = MethodCall("addError", mapOf(
            "message" to message,
            "source" to "RumErrorSource.network",
            "stackTrace" to stackTrace,
            "errorType" to errorType,
            "attributes" to mapOf(
                attributeKey to attributeValue
            )
        ))
        val mockResult = mockk<MethodChannel.Result>()
        every { mockResult.success(any()) } returns Unit

        // WHEN
        plugin.onMethodCall(call, mockResult)

        // THEN
        verify { mockMonitor.addErrorWithStacktrace(message, RumErrorSource.NETWORK,
            stackTrace, mapOf(
                attributeKey to attributeValue,
                "_dd.error_type" to errorType
            )) }
        verify { mockResult.success(null) }
    }

    @Test
    fun `M call monitor addAction W addAction is called`(
        @StringForgery name: String,
        @StringForgery attributeKey: String,
        @StringForgery attributeValue: String
    ) {
        // GIVEN
        val call = MethodCall("addAction", mapOf(
            "type" to "RumActionType.tap",
            "name" to name,
            "attributes" to mapOf(
                attributeKey to attributeValue
            )
        ))
        val mockResult = mockk<MethodChannel.Result>()
        every { mockResult.success(any()) } returns Unit

        // WHEN
        plugin.onMethodCall(call, mockResult)

        // THEN
        verify { mockMonitor.addAction(RumActionType.TAP, name, mapOf(
            attributeKey to attributeValue
        )) }
        verify { mockResult.success(null) }
    }

    @Test
    fun `M call monitor startAction W startAction is called`(
        @StringForgery name: String,
        @StringForgery attributeKey: String,
        @StringForgery attributeValue: String
    ) {
        // GIVEN
        val call = MethodCall("startAction", mapOf(
            "type" to "RumActionType.scroll",
            "name" to name,
            "attributes" to mapOf(
                attributeKey to attributeValue
            )
        ))
        val mockResult = mockk<MethodChannel.Result>()
        every { mockResult.success(any()) } returns Unit

        // WHEN
        plugin.onMethodCall(call, mockResult)

        // THEN
        verify { mockMonitor.startAction(RumActionType.SCROLL, name, mapOf(
            attributeKey to attributeValue
        )) }
        verify { mockResult.success(null) }
    }

    @Test
    fun `M call monitor stopAction W stopAction is called`(
        @StringForgery name: String,
        @StringForgery attributeKey: String,
        @StringForgery attributeValue: String
    ) {
        // GIVEN
        val call = MethodCall("stopAction", mapOf(
            "type" to "RumActionType.swipe",
            "name" to name,
            "attributes" to mapOf(
                attributeKey to attributeValue
            )
        ))
        val mockResult = mockk<MethodChannel.Result>()
        every { mockResult.success(any()) } returns Unit

        // WHEN
        plugin.onMethodCall(call, mockResult)

        // THEN
        verify { mockMonitor.stopAction(RumActionType.SWIPE, name, mapOf(
            attributeKey to attributeValue
        )) }
        verify { mockResult.success(null) }
    }

    @Test
    fun `M call monitor startOperation W startOperation is called`(
        @StringForgery name: String,
        @StringForgery operationKey: String,
        @StringForgery attributeKey: String,
        @StringForgery attributeValue: String
    ){
        // GIVEN
        val call = MethodCall("startOperation", mapOf(
            "name" to name,
            "operationKey" to operationKey,
            "attributes" to mapOf(
                attributeKey to attributeValue
            )
        ))
        val mockResult = mockk<MethodChannel.Result>()
        every { mockResult.success(any())} returns Unit

        // WHEN
        plugin.onMethodCall(call, mockResult)

        // THEN
        verify { mockMonitor.startOperation(name, operationKey, OperationOptions.Empty, mapOf(
            attributeKey to attributeValue
        )) }
        verify { mockResult.success(null) }
    }

    @Test
    fun `M call monitor succeedOperation W succeedOperation is called`(
        @StringForgery name: String,
        @StringForgery operationKey: String,
        @StringForgery attributeKey: String,
        @StringForgery attributeValue: String
    ){
        // GIVEN
        val call = MethodCall("succeedOperation", mapOf(
            "name" to name,
            "operationKey" to operationKey,
            "attributes" to mapOf(
                attributeKey to attributeValue
            )
        ))
        val mockResult = mockk<MethodChannel.Result>()
        every { mockResult.success(any())} returns Unit

        // WHEN
        plugin.onMethodCall(call, mockResult)

        // THEN
        verify { mockMonitor.succeedOperation(name, operationKey, mapOf(
            attributeKey to attributeValue
        )) }
        verify { mockResult.success(null) }
    }

    @Test
    fun `M call monitor failOperation W failOperation is called`(
        @StringForgery name: String,
        @StringForgery operationKey: String,
        @StringForgery attributeKey: String,
        @StringForgery attributeValue: String
    ){
        // GIVEN
        val call = MethodCall("failOperation", mapOf(
            "name" to name,
            "operationKey" to operationKey,
            "failureReason" to "RumOperationFailureReason.abandoned",
            "attributes" to mapOf(
                attributeKey to attributeValue
            )
        ))
        val mockResult = mockk<MethodChannel.Result>()
        every { mockResult.success(any())} returns Unit

        // WHEN
        plugin.onMethodCall(call, mockResult)

        // THEN
        verify { mockMonitor.failOperation(name, operationKey, FailureReason.ABANDONED, mapOf(
            attributeKey to attributeValue
        )) }
        verify { mockResult.success(null) }
    }

    @Test
    fun `M call internal addLongTask W reportLongTask is called`(
        @LongForgery at: Long,
        @IntForgery duration: Int
    ) {
        // GIVEN
        val call = MethodCall("reportLongTask", mapOf(
            "at" to at,
            "duration" to duration
        ))
        val mockResult = mockk<MethodChannel.Result>()
        every { mockResult.success(any()) } returns Unit

        // WHEN
        plugin.onMethodCall(call, mockResult)

        // THEN
        val durationNs = TimeUnit.MILLISECONDS.toNanos(duration.toLong())
        verify { mockMonitor._getInternal().addLongTask(durationNs, "") }
        verify { mockResult.success(null) }
    }

    @Test
    fun `M call internal updatePerformanceMetrics W updatePerformanceMetrics is called`(
        forge: Forge,
    ) {
        // GIVEN
        val buildTimes = forge.aList { forge.aDouble() }
        val rasterTimes = forge.aList { forge.aDouble() }
        val call = MethodCall( "updatePerformanceMetrics", mapOf(
            "buildTimes" to buildTimes,
            "rasterTimes" to rasterTimes,
        ))
        val mockResult = mockk<MethodChannel.Result>()
        every { mockResult.success(any()) } returns Unit

        // WHEN
        plugin.onMethodCall(call, mockResult)

        // THEN
        for (raster in rasterTimes) {
            verify {
                mockMonitor._getInternal().updatePerformanceMetric(RumPerformanceMetric.FLUTTER_RASTER_TIME, raster)
            }
        }
        for (build in buildTimes) {
            verify {
                mockMonitor._getInternal().updatePerformanceMetric(RumPerformanceMetric.FLUTTER_BUILD_TIME, build)
            }
        }
        verify { mockResult.success(null) }
    }

    @Test
    fun `M call internal setInternalViewAttribute W setInternalViewAttribute is called`(
        forge: Forge,
    ) {
        // GIVEN
        val key = forge.anAlphabeticalString()
        val value = forge.aValueFrom(
            listOf(
                forge.aBool(),
                forge.anInt(),
                forge.aLong(),
                forge.aFloat(),
                forge.aDouble(),
                forge.anAsciiString(),
                forge.aList { anAlphabeticalString() },
            ).associateBy { forge.anAlphabeticalString() }
        )
        val mockResult = mockk<MethodChannel.Result>()
        every { mockResult.success(any()) } returns Unit

        // WHEN
        val call = MethodCall( "setInternalViewAttribute", mapOf(
            "key" to key,
            "value" to value,
        ))
        plugin.onMethodCall(call, mockResult)

        // THEN
        val expectedValue = when (value) {
            is Int -> value.toLong()
            else -> value
        }
        verify { mockMonitor._getInternal().setInternalViewAttribute(key, expectedValue) }
        verify { mockResult.success(null) }
    }

    private val contracts = listOf(
        Contract("startView", mapOf(
            "key" to ContractParameter.Type(SupportedContractType.STRING),
            "name" to ContractParameter.Type(SupportedContractType.STRING),
            "attributes" to ContractParameter.Type(SupportedContractType.MAP),
        )),
        Contract("stopView", mapOf(
            "key" to ContractParameter.Type(SupportedContractType.STRING),
            "attributes" to ContractParameter.Type(SupportedContractType.MAP),
        )),
        Contract("addTiming", mapOf(
            "name" to ContractParameter.Type(SupportedContractType.STRING),
        )),
        Contract("addViewLoadingTime", mapOf(
            "overwrite" to ContractParameter.Type(SupportedContractType.BOOL),
        )),
        Contract("startResource", mapOf(
            "key" to ContractParameter.Type(SupportedContractType.STRING),
            "url" to ContractParameter.Type(SupportedContractType.STRING),
            "httpMethod" to ContractParameter.Type(SupportedContractType.STRING),
            "attributes" to ContractParameter.Type(SupportedContractType.MAP),
        )),
        Contract("stopResource", mapOf(
            "key" to ContractParameter.Type(SupportedContractType.STRING),
            "kind" to ContractParameter.Type(SupportedContractType.STRING),
            "attributes" to ContractParameter.Type(SupportedContractType.MAP),
        )),
        Contract("stopResourceWithError", mapOf(
            "key" to ContractParameter.Type(SupportedContractType.STRING),
            "message" to ContractParameter.Type(SupportedContractType.STRING),
            "type" to ContractParameter.Type(SupportedContractType.STRING),
            "attributes" to ContractParameter.Type(SupportedContractType.MAP),
        )),
        Contract("addError", mapOf(
            "message" to ContractParameter.Type(SupportedContractType.STRING),
            "source" to ContractParameter.Type(SupportedContractType.STRING),
            "attributes" to ContractParameter.Type(SupportedContractType.MAP),
        )),
        Contract("addAction", mapOf(
            "type" to ContractParameter.Type(SupportedContractType.STRING),
            "name" to ContractParameter.Type(SupportedContractType.STRING),
            "attributes" to ContractParameter.Type(SupportedContractType.MAP),
        )),
        Contract("startAction", mapOf(
            "type" to ContractParameter.Type(SupportedContractType.STRING),
            "name" to ContractParameter.Type(SupportedContractType.STRING),
            "attributes" to ContractParameter.Type(SupportedContractType.MAP),
        )),
        Contract("stopAction", mapOf(
            "type" to ContractParameter.Type(SupportedContractType.STRING),
            "name" to ContractParameter.Type(SupportedContractType.STRING),
            "attributes" to ContractParameter.Type(SupportedContractType.MAP),
        )),
        Contract("addAttribute", mapOf(
            "key" to ContractParameter.Type(SupportedContractType.STRING),
            "value" to ContractParameter.Type(SupportedContractType.STRING),
        )),
        Contract("removeAttribute", mapOf(
            "key" to ContractParameter.Type(SupportedContractType.STRING)
        )),
        Contract("addViewAttributes", mapOf(
            "attributes" to ContractParameter.Type(SupportedContractType.MAP),
        )),
        Contract("removeViewAttributes", mapOf(
            "keys" to ContractParameter.Type(SupportedContractType.LIST)
        )),
        // Make sure `reportLongTask` can use both Ints and Longs in both parameters.
        Contract("reportLongTask", mapOf(
            "at" to ContractParameter.Type(SupportedContractType.INT),
            "duration" to ContractParameter.Type(SupportedContractType.INT)
        )),
        Contract("reportLongTask", mapOf(
            "at" to ContractParameter.Type(SupportedContractType.LONG),
            "duration" to ContractParameter.Type(SupportedContractType.LONG)
        )),
        Contract("updatePerformanceMetrics", mapOf(
            "buildTimes" to ContractParameter.Type(SupportedContractType.LIST),
            "rasterTimes" to ContractParameter.Type(SupportedContractType.LIST),
        )),
        Contract("addFeatureFlagEvaluation", mapOf(
            "name" to ContractParameter.Type(SupportedContractType.STRING),
            "value" to ContractParameter.Type(SupportedContractType.ANY),
        )),
        Contract("setInternalViewAttribute", mapOf(
            "key" to ContractParameter.Type(SupportedContractType.STRING),
            "value" to ContractParameter.Type(SupportedContractType.ANY),
        )),
        Contract("startOperation", mapOf(
            "name" to ContractParameter.Type(SupportedContractType.STRING),
            "attributes" to ContractParameter.Type(SupportedContractType.MAP)
        )),
        Contract("succeedOperation", mapOf(
            "name" to ContractParameter.Type(SupportedContractType.STRING),
            "attributes" to ContractParameter.Type(SupportedContractType.MAP)
        )),
        Contract("failOperation", mapOf(
            "name" to ContractParameter.Type(SupportedContractType.STRING),
            "failureReason" to ContractParameter.Type(SupportedContractType.STRING),
            "attributes" to ContractParameter.Type(SupportedContractType.MAP)
        )),
        Contract("stopSession", mapOf())
    )

    @Test
    fun `M report contract violation W missing parameters in contract`(
        forge: Forge
    ) {
        testContracts(contracts, forge, plugin)
    }

    private interface MockableRumMonitor : RumMonitor {
        // Redeclare the JVM-synthetic SDK method so MockK can implement it.
        override fun _getInternal(): _RumInternalProxy
    }
}
