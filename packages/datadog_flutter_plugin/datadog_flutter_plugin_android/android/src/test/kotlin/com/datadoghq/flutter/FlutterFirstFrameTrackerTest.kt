/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2016-Present Datadog, Inc.
 */
package com.datadoghq.flutter

import assertk.assertThat
import assertk.assertions.containsExactly
import assertk.assertions.isEmpty
import assertk.assertions.isEqualTo
import assertk.assertions.isFalse
import assertk.assertions.isTrue
import io.flutter.embedding.engine.renderer.FlutterRenderer
import io.flutter.embedding.engine.renderer.FlutterUiDisplayListener
import io.mockk.every
import io.mockk.mockk
import io.mockk.slot
import io.mockk.verify
import org.junit.jupiter.api.BeforeEach
import org.junit.jupiter.api.Test

class FlutterFirstFrameTrackerTest {
    private val fakeFirstFrameTimestampNs = 123_456_789L
    private lateinit var tracker: FlutterFirstFrameTracker
    private val reportedTimestamps = mutableListOf<Long>()

    @BeforeEach
    fun `set up`() {
        reportedTimestamps.clear()
        tracker = FlutterFirstFrameTracker(timeProviderNs = { fakeFirstFrameTimestampNs })
    }

    @Test
    fun `M not be able to report W observe() {no source}`() {
        // WHEN
        tracker.observe(null)

        // THEN
        assertThat(tracker.canReport).isFalse()
    }

    @Test
    fun `M not be able to report W observe() {source already displays Flutter UI}`() {
        // GIVEN
        val source = FirstFrameSourceStub(isDisplayingFlutterUi = true)

        // WHEN
        tracker.observe(source)

        // THEN
        assertThat(tracker.canReport).isFalse()
        assertThat(source.isObserved).isFalse()
    }

    @Test
    fun `M be able to report W observe() {source not displaying Flutter UI yet}`() {
        // GIVEN
        val source = FirstFrameSourceStub()

        // WHEN
        tracker.observe(source)

        // THEN
        assertThat(tracker.canReport).isTrue()
        assertThat(source.isObserved).isTrue()
    }

    @Test
    fun `M report the first frame W report() {first frame displayed before}`() {
        // GIVEN
        val source = FirstFrameSourceStub()
        tracker.observe(source)
        source.displayFirstFrame()

        // WHEN
        tracker.report { reportedTimestamps.add(it) }

        // THEN
        assertThat(tracker.canReport).isTrue()
        assertThat(reportedTimestamps).containsExactly(fakeFirstFrameTimestampNs)
    }

    @Test
    fun `M report the first frame when displayed W report() {first frame displayed after}`() {
        // GIVEN
        val source = FirstFrameSourceStub()
        tracker.observe(source)
        tracker.report { reportedTimestamps.add(it) }
        assertThat(reportedTimestamps).isEmpty()

        // WHEN
        source.displayFirstFrame()

        // THEN
        assertThat(reportedTimestamps).containsExactly(fakeFirstFrameTimestampNs)
    }

    @Test
    fun `M report the first frame only once W report() {called several times}`() {
        // GIVEN
        val source = FirstFrameSourceStub()
        tracker.observe(source)
        source.displayFirstFrame()

        // WHEN
        tracker.report { reportedTimestamps.add(it) }
        tracker.report { reportedTimestamps.add(it) }
        source.displayFirstFrame()

        // THEN
        assertThat(reportedTimestamps).containsExactly(fakeFirstFrameTimestampNs)
    }

    @Test
    fun `M not observe another source W observe() {already observing}`() {
        // GIVEN
        val firstSource = FirstFrameSourceStub()
        val secondSource = FirstFrameSourceStub()

        // WHEN
        tracker.observe(firstSource)
        tracker.observe(secondSource)

        // THEN
        assertThat(firstSource.isObserved).isTrue()
        assertThat(secondSource.isObserved).isFalse()
    }

    @Test
    fun `M notify once and stop listening W observeFirstDisplay() {renderer displays Flutter UI}`() {
        // GIVEN
        val renderer = mockk<FlutterRenderer>(relaxed = true)
        val listener = slot<FlutterUiDisplayListener>()
        every { renderer.addIsDisplayingFlutterUiListener(capture(listener)) } returns Unit
        var displayCount = 0
        FlutterRendererFirstFrameSource(renderer).observeFirstDisplay { displayCount++ }

        // WHEN
        listener.captured.onFlutterUiDisplayed()

        // THEN
        assertThat(displayCount).isEqualTo(1)
        verify { renderer.removeIsDisplayingFlutterUiListener(listener.captured) }
    }

    private class FirstFrameSourceStub(
        override var isDisplayingFlutterUi: Boolean = false
    ) : FlutterFirstFrameSource {
        private var onDisplay: (() -> Unit)? = null

        val isObserved: Boolean get() = onDisplay != null

        override fun observeFirstDisplay(onDisplay: () -> Unit) {
            this.onDisplay = onDisplay
        }

        fun displayFirstFrame() {
            isDisplayingFlutterUi = true
            onDisplay?.invoke()
        }
    }
}
