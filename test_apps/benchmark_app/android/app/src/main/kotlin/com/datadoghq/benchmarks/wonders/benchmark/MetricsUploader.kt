/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2026-Present Datadog, Inc.
 */

package com.datadoghq.benchmarks.wonders.benchmark

import android.util.Log
import org.json.JSONArray
import org.json.JSONObject
import java.io.IOException
import java.net.HttpURLConnection
import java.net.URL

/**
 * Submits gauges to the Datadog metrics intake
 * (https://docs.datadoghq.com/api/latest/metrics/#submit-metrics).
 *
 * Called on the vitals thread. Nothing is stored on disk or retried: a lost
 * upload is a gap in the graph.
 */
internal class MetricsUploader(
    private val apiKey: String,
    site: String
) {
    data class Serie(
        val metric: String,
        val value: Double,
        val timestamp: Long,
        val tags: List<String>,
        val unit: String?
    ) {
        fun toJson(): JSONObject = JSONObject().apply {
            put("metric", metric)
            put("type", GAUGE)
            put("points", JSONArray().put(JSONObject().put("timestamp", timestamp).put("value", value)))
            put("tags", JSONArray(tags))
            unit?.let { put("unit", it) }
        }

        companion object {
            fun gauge(metric: String, value: Double, timestamp: Long, tags: List<String>, unit: String? = null) =
                Serie(metric, value, timestamp, tags, unit)
        }
    }

    private val intake = URL("https://${apiHost(site)}/api/v2/series")

    fun submit(series: List<Serie>) {
        if (series.isEmpty() || apiKey.isEmpty()) return
        val body = JSONObject().put("series", JSONArray(series.map { it.toJson() })).toString()

        val connection = intake.openConnection() as HttpURLConnection
        try {
            connection.requestMethod = "POST"
            connection.connectTimeout = TIMEOUT_MS
            connection.readTimeout = TIMEOUT_MS
            connection.doOutput = true
            connection.useCaches = false
            connection.setRequestProperty("Content-Type", "application/json")
            connection.setRequestProperty("DD-API-KEY", apiKey)
            connection.outputStream.use { it.write(body.toByteArray()) }
            val status = connection.responseCode
            if (status !in HTTP_OK_RANGE) {
                Log.w(TAG, "Metrics upload rejected: HTTP $status")
            }
        } catch (e: IOException) {
            Log.w(TAG, "Metrics upload failed: ${e.message}")
        } finally {
            connection.disconnect()
        }
    }

    private companion object {
        const val TAG = "Benchmark"
        const val GAUGE = 3
        const val TIMEOUT_MS = 10_000
        val HTTP_OK_RANGE = 200..299

        fun apiHost(site: String) = when (site) {
            "us3" -> "api.us3.datadoghq.com"
            "us5" -> "api.us5.datadoghq.com"
            "eu1" -> "api.datadoghq.eu"
            "ap1" -> "api.ap1.datadoghq.com"
            "ap2" -> "api.ap2.datadoghq.com"
            "us1_fed" -> "api.ddog-gov.com"
            else -> "api.datadoghq.com"
        }
    }
}
