/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2016-Present Datadog, Inc.
 */
package com.datadoghq.flutter.profiling

import com.datadog.android.profiling.ExperimentalProfilingApi
import com.datadog.android.profiling.ProfilingConfiguration
import fr.xgouchet.elmyr.Forge
import fr.xgouchet.elmyr.junit5.ForgeExtension
import io.flutter.plugin.common.MethodCall
import io.flutter.plugin.common.MethodChannel
import io.mockk.every
import io.mockk.mockk
import io.mockk.verify
import org.junit.jupiter.api.Assertions.assertEquals
import org.junit.jupiter.api.Test
import org.junit.jupiter.api.extension.ExtendWith
import org.junit.jupiter.params.ParameterizedTest
import org.junit.jupiter.params.provider.ValueSource

@OptIn(ExperimentalProfilingApi::class)
@ExtendWith(ForgeExtension::class)
class DatadogProfilingPluginTest {

    private fun mockResult() = mockk<MethodChannel.Result>(relaxed = true)

    @Test
    fun `M enable profiling W enable { sdkInt 35 }`(forge: Forge) {
        // GIVEN
        val captured = mutableListOf<ProfilingConfiguration>()
        val plugin = DatadogProfilingPlugin({ 35 }, { captured.add(it) })
        val rate = forge.aFloat(0f, 100f)
        val call = MethodCall("enable", mapOf("continuousSampleRate" to rate.toDouble()))
        val result = mockResult()

        // WHEN
        plugin.onMethodCall(call, result)

        // THEN
        assertEquals(
            listOf(ProfilingConfiguration.Builder().setContinuousSampleRate(rate).build()),
            captured
        )
        verify { result.success(null) }
    }

    @ParameterizedTest
    @ValueSource(ints = [23, 34])
    fun `M succeed without enabling W sdkInt below 35`(sdkInt: Int) {
        // GIVEN
        var called = false
        val plugin = DatadogProfilingPlugin({ sdkInt }, { called = true })
        val result = mockResult()

        // WHEN
        plugin.onMethodCall(MethodCall("enable", emptyMap<String, Any?>()), result)

        // THEN
        assertEquals(false, called)
        verify { result.success(null) }
    }

    @Test
    fun `M map all arguments W buildConfiguration`(forge: Forge) {
        // GIVEN
        val launchRate = forge.aFloat(0f, 100f)
        val continuousRate = forge.aFloat(0f, 100f)
        val endpoint = forge.aStringMatching("https://[a-z]{5,10}\\.example\\.com")

        // WHEN
        val config = buildConfiguration(
            mapOf(
                "applicationLaunchSampleRate" to launchRate.toDouble(),
                "continuousSampleRate" to continuousRate.toDouble(),
                "customEndpoint" to endpoint,
                "enableAnrTrigger" to false
            )
        )

        // THEN
        assertEquals(
            ProfilingConfiguration.Builder()
                .setApplicationLaunchSampleRate(launchRate)
                .setContinuousSampleRate(continuousRate)
                .useCustomEndpoint(endpoint)
                .enableAnrTrigger(false)
                .build(),
            config
        )
    }

    @Test
    fun `M keep native defaults W buildConfiguration { empty args }`() {
        assertEquals(ProfilingConfiguration.DEFAULT, buildConfiguration(emptyMap()))
    }

    @Test
    fun `M report contract violation W enable { wrong type }`(forge: Forge) {
        // GIVEN
        val plugin = DatadogProfilingPlugin({ 35 }, { })
        val call = MethodCall("enable", mapOf("continuousSampleRate" to "x"))
        val result = mockResult()

        // WHEN
        plugin.onMethodCall(call, result)

        // THEN
        verify { result.error("DatadogSdk:ContractViolation", any(), any()) }
    }

    @Test
    fun `M not implemented W unknown method`(forge: Forge) {
        // GIVEN
        val plugin = DatadogProfilingPlugin({ 35 }, { })
        val result = mockResult()

        // WHEN
        plugin.onMethodCall(MethodCall(forge.anAlphabeticalString(), null), result)

        // THEN
        verify { result.notImplemented() }
    }
}
