/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2016-Present Datadog, Inc.
 */
package com.datadoghq.flutter

import assertk.assertThat
import assertk.assertions.isNull
import assertk.assertions.isSameAs
import com.datadog.android.Datadog
import com.datadog.android.api.context.DatadogContext
import com.datadog.android.api.feature.Feature
import com.datadog.android.core.InternalSdkCore
import io.mockk.every
import io.mockk.mockk
import io.mockk.mockkStatic
import io.mockk.unmockkStatic
import java.util.concurrent.CompletableFuture
import org.junit.jupiter.api.AfterEach
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test

class CoreContextReaderBindingTest {
    @BeforeEach
    fun beforeEach() {
        mockkStatic(Datadog::class)
        DatadogSdkPlugin.clearCoreContextReader()
    }

    @AfterEach
    fun afterEach() {
        DatadogSdkPlugin.clearCoreContextReader()
        unmockkStatic(Datadog::class)
    }

    private fun coreReturning(context: DatadogContext): InternalSdkCore {
        val core = mockk<InternalSdkCore>()
        every { core.getDatadogContextFuture(setOf(Feature.RUM_FEATURE_NAME, Feature.TRACING_FEATURE_NAME)) } answers {
            CompletableFuture.completedFuture(context)
        }
        return core
    }

    @Test
    fun `M return null W getCoreContext() {SDK not initialized}`() {
        // Given
        every { Datadog.isInitialized(any()) } returns false

        // When
        DatadogSdkPlugin.ensureCoreContextReader()

        // Then
        assertThat(DatadogSdkPlugin.getCoreContext()).isNull()
    }

    @Test
    fun `M read from the new SDK instance W ensureCoreContextReader() {SDK restarted natively}`() {
        // Given
        val oldContext = mockk<DatadogContext>()
        val newContext = mockk<DatadogContext>()
        val oldCore = coreReturning(oldContext)
        val newCore = coreReturning(newContext)
        every { Datadog.isInitialized(any()) } returns true
        every { Datadog.getInstance(any()) } returns oldCore
        DatadogSdkPlugin.ensureCoreContextReader()
        assertThat(DatadogSdkPlugin.getCoreContext()).isSameAs(oldContext)

        // When
        every { Datadog.getInstance(any()) } returns newCore
        DatadogSdkPlugin.ensureCoreContextReader()

        // Then
        assertThat(DatadogSdkPlugin.getCoreContext()).isSameAs(newContext)
    }

    @Test
    fun `M return null W getCoreContext() {reader cleared on shutdown}`() {
        // Given
        every { Datadog.isInitialized(any()) } returns true
        every { Datadog.getInstance(any()) } returns coreReturning(mockk())
        DatadogSdkPlugin.ensureCoreContextReader()

        // When
        DatadogSdkPlugin.clearCoreContextReader()

        // Then
        assertThat(DatadogSdkPlugin.getCoreContext()).isNull()
    }
}
