/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2016-Present Datadog, Inc.
 */
package com.datadoghq.flutter

import io.flutter.embedding.engine.renderer.FlutterRenderer
import io.flutter.embedding.engine.renderer.FlutterUiDisplayListener

/**
 * A view that can tell when it first displays Flutter UI.
 */
internal interface FlutterFirstFrameSource {
    val isDisplayingFlutterUi: Boolean

    /**
     * Calls [onDisplay] once, the first time the view displays Flutter UI.
     */
    fun observeFirstDisplay(onDisplay: () -> Unit)
}

/**
 * Records the time Flutter displays its first frame and reports it, once, for Time to Initial
 * Display (TTID).
 *
 * @param timeProviderNs the clock the first frame time is read from, [System.nanoTime] by default,
 * which the RUM SDK measures TTID with.
 */
internal class FlutterFirstFrameTracker(
    private val timeProviderNs: () -> Long = System::nanoTime
) {
    private var isObserving = false
    private var firstFrameTimestampNs: Long? = null
    private var reporter: ((Long) -> Unit)? = null
    private var hasReported = false

    /**
     * Whether the tracker saw the first frame or is waiting for it.
     */
    val canReport: Boolean
        get() = firstFrameTimestampNs != null || isObserving

    /**
     * Starts waiting for the first frame of [source].
     *
     * Does nothing if the tracker is already waiting for or saw a first frame, or if [source]
     * already displays Flutter UI, because the time of its first frame is then unknown.
     */
    fun observe(source: FlutterFirstFrameSource?) {
        val isTracking = isObserving || firstFrameTimestampNs != null
        if (isTracking || source == null || source.isDisplayingFlutterUi) {
            return
        }
        isObserving = true
        source.observeFirstDisplay { didDisplayFirstFrame() }
    }

    /**
     * Reports the first frame time to [reporter], now if the first frame was displayed, or when it
     * is.
     */
    fun report(reporter: (Long) -> Unit) {
        this.reporter = reporter
        reportIfNeeded()
    }

    private fun didDisplayFirstFrame() {
        if (firstFrameTimestampNs != null) {
            return
        }
        firstFrameTimestampNs = timeProviderNs()
        isObserving = false
        reportIfNeeded()
    }

    private fun reportIfNeeded() {
        val timestampNs = firstFrameTimestampNs
        val currentReporter = reporter
        if (hasReported || timestampNs == null || currentReporter == null) {
            return
        }
        hasReported = true
        reporter = null
        currentReporter(timestampNs)
    }
}

/**
 * Reports the first time a [FlutterRenderer] paints Flutter UI.
 */
internal class FlutterRendererFirstFrameSource(
    private val renderer: FlutterRenderer
) : FlutterFirstFrameSource {
    override val isDisplayingFlutterUi: Boolean
        get() = renderer.isDisplayingFlutterUi

    override fun observeFirstDisplay(onDisplay: () -> Unit) {
        val listener = object : FlutterUiDisplayListener {
            override fun onFlutterUiDisplayed() {
                renderer.removeIsDisplayingFlutterUiListener(this)
                onDisplay()
            }

            override fun onFlutterUiNoLongerDisplayed() {
                // Only the first display matters.
            }
        }
        renderer.addIsDisplayingFlutterUiListener(listener)
    }
}
