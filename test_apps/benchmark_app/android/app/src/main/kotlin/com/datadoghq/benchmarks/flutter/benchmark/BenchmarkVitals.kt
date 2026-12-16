/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2026-Present Datadog, Inc.
 */

package com.datadoghq.benchmarks.flutter.benchmark

import android.os.Process
import android.os.SystemClock
import android.system.Os
import android.system.OsConstants
import android.util.Log
import java.io.File
import java.util.concurrent.Executors
import java.util.concurrent.TimeUnit

/**
 * Samples the app's CPU and memory and uploads them as Datadog metrics.
 *
 * Memory follows the Android SDK benchmark (`VmRSS` from `/proc/self/status`),
 * reporting the highest value of each interval.
 *
 * CPU is the share of one core the app used over each interval (100 = one
 * core fully busy), from the `utime + stime` clock ticks in `/proc`. It is
 * split by Flutter thread (names from `/proc/self/task/<tid>/stat`):
 *
 * - `main`: the platform thread. Since Flutter 3.29 it also runs the Dart UI
 *   isolate (build, layout, Session Replay capture).
 * - `ui`: the Dart UI thread (`1.ui`), when not merged with the platform thread.
 * - `raster`: Flutter's raster thread (`1.raster`).
 * - `dart`: Dart VM worker threads: background isolates (the Session Replay
 *   processor), garbage collection, compilation.
 * - `other`: everything else, including threads that ended in the interval.
 */
internal class BenchmarkVitals(
    private val uploader: MetricsUploader,
    private val tags: List<String>,
    private val intervalSeconds: Long
) {
    private val executor = Executors.newSingleThreadScheduledExecutor { runnable ->
        Thread(runnable, "benchmark-vitals")
    }

    // Uploads block on the network, so they run on their own thread and never
    // delay the samplers.
    private val uploadExecutor = Executors.newSingleThreadExecutor { runnable ->
        Thread(runnable, "benchmark-upload")
    }

    private val clockTicksPerSecond = Os.sysconf(OsConstants._SC_CLK_TCK).toDouble().takeIf { it > 0 } ?: DEFAULT_CLK_TCK
    private val mainTid = Process.myPid()

    // Only touched on the executor thread.
    private var maxRss = 0.0
    private var lastSample: CpuSample? = null
    private val pending = mutableListOf<MetricsUploader.Serie>()

    fun start() {
        executor.execute { lastSample = sampleCpu() }
        executor.scheduleWithFixedDelay(::sampleMemory, 0, MEMORY_PERIOD_MS, TimeUnit.MILLISECONDS)
        executor.scheduleAtFixedRate(::flush, intervalSeconds, intervalSeconds, TimeUnit.SECONDS)
    }

    fun record(gauges: Map<String, Double>, timestamp: Long) {
        executor.execute {
            gauges.forEach { (name, value) ->
                if (value.isFinite()) pending += MetricsUploader.Serie.gauge(name, value, timestamp, tags)
            }
        }
    }

    // region Sampling

    private fun sampleMemory() {
        val rssKb = runCatching {
            File("/proc/self/status").useLines { lines ->
                lines.firstNotNullOfOrNull { VM_RSS.matchEntire(it)?.groupValues?.get(1) }
            }
        }.getOrNull()?.toDoubleOrNull() ?: return
        maxRss = maxOf(maxRss, rssKb * BYTES_PER_KB)
    }

    private enum class Category(val metric: String) { MAIN("main"), UI("ui"), RASTER("raster"), DART("dart") }

    private class CpuSample(
        val uptimeNanos: Long,
        /** Clock ticks of the whole process, including ended threads. */
        val total: Long,
        /** Clock ticks of each live thread, by thread ID. */
        val threads: Map<Int, Pair<Category?, Long>>
    )

    private fun category(tid: Int, name: String): Category? = when {
        tid == mainTid -> Category.MAIN
        name.endsWith(".ui") -> Category.UI
        name.endsWith(".raster") -> Category.RASTER
        name.startsWith("DartWorker") -> Category.DART
        else -> null
    }

    private fun sampleCpu(): CpuSample? {
        val total = readStat(File("/proc/self/stat"))?.second ?: return null
        val threads = mutableMapOf<Int, Pair<Category?, Long>>()
        File("/proc/self/task").listFiles()?.forEach { dir ->
            val tid = dir.name.toIntOrNull() ?: return@forEach
            val (name, ticks) = readStat(File(dir, "stat")) ?: return@forEach
            threads[tid] = category(tid, name) to ticks
        }
        return CpuSample(SystemClock.elapsedRealtimeNanos(), total, threads)
    }

    /**
     * Returns the thread name and `utime + stime` from a `stat` file.
     */
    private fun readStat(file: File): Pair<String, Long>? {
        val stat = runCatching { file.readText() }.getOrNull() ?: return null
        val open = stat.indexOf('(')
        val close = stat.lastIndexOf(')')
        if (open < 0 || close < open) return null
        val name = stat.substring(open + 1, close)
        val fields = stat.substring(close + 2).split(' ')
        val utime = fields.getOrNull(UTIME_INDEX)?.toLongOrNull() ?: return null
        val stime = fields.getOrNull(STIME_INDEX)?.toLongOrNull() ?: return null
        return name to (utime + stime)
    }

    // endregion

    // region Upload

    private fun flush() {
        try {
            val timestamp = System.currentTimeMillis() / MILLIS_PER_SECOND
            val series = pending.toMutableList()
            pending.clear()

            val current = sampleCpu()
            val previous = lastSample
            if (current != null && previous != null) {
                val wallSeconds = (current.uptimeNanos - previous.uptimeNanos) / NANOS_PER_SECOND
                if (wallSeconds > 0) {
                    fun percent(ticks: Long) = ticks / clockTicksPerSecond / wallSeconds * PERCENT
                    val total = maxOf(0L, current.total - previous.total)
                    val byCategory = mutableMapOf<Category, Long>()
                    current.threads.forEach { (tid, thread) ->
                        val category = thread.first ?: return@forEach
                        // A thread that started in this interval counts from zero.
                        val delta = thread.second - (previous.threads[tid]?.second ?: 0L)
                        byCategory[category] = (byCategory[category] ?: 0L) + maxOf(0L, delta)
                    }
                    val categorized = byCategory.values.sum()

                    series += MetricsUploader.Serie.gauge("flutter.benchmark.cpu", percent(total), timestamp, tags, "percent")
                    Category.values().forEach { category ->
                        series += MetricsUploader.Serie.gauge(
                            "flutter.benchmark.cpu.${category.metric}",
                            percent(byCategory[category] ?: 0L),
                            timestamp,
                            tags,
                            "percent"
                        )
                    }
                    series += MetricsUploader.Serie.gauge(
                        "flutter.benchmark.cpu.other",
                        percent(maxOf(0L, total - categorized)),
                        timestamp,
                        tags,
                        "percent"
                    )
                    Log.i(
                        TAG,
                        "cpu=%.1f%% main=%.1f%% raster=%.1f%% dart=%.1f%% memory=%.1fMB".format(
                            percent(total),
                            percent(byCategory[Category.MAIN] ?: 0L),
                            percent(byCategory[Category.RASTER] ?: 0L),
                            percent(byCategory[Category.DART] ?: 0L),
                            maxRss / BYTES_PER_MB
                        )
                    )
                }
            }
            if (current != null) lastSample = current

            if (maxRss > 0) {
                series += MetricsUploader.Serie.gauge("flutter.benchmark.memory", maxRss, timestamp, tags, "byte")
                maxRss = 0.0
            }

            uploadExecutor.execute { uploader.submit(series) }
        } catch (@Suppress("TooGenericExceptionCaught") e: Exception) {
            // A failing flush must not stop the scheduled executor.
            Log.e(TAG, "Vitals flush failed", e)
        }
    }

    // endregion

    private companion object {
        const val TAG = "Benchmark"
        const val MEMORY_PERIOD_MS = 250L
        const val DEFAULT_CLK_TCK = 100.0
        const val UTIME_INDEX = 11
        const val STIME_INDEX = 12
        const val BYTES_PER_KB = 1024.0
        const val BYTES_PER_MB = 1024.0 * 1024.0
        const val MILLIS_PER_SECOND = 1000L
        const val NANOS_PER_SECOND = 1_000_000_000.0
        const val PERCENT = 100.0
        val VM_RSS = Regex("VmRSS:\\s+(\\d+) kB")
    }
}
