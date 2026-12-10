/*
 * Unless explicitly stated otherwise all files in this repository are licensed under the Apache License Version 2.0.
 * This product includes software developed at Datadog (https://www.datadoghq.com/).
 * Copyright 2016-Present Datadog, Inc.
 */
package com.datadoghq.flutter

import com.datadog.android.api.context.DatadogContext
import com.datadog.android.api.context.UserInfo
import com.datadog.android.api.feature.Feature
import com.datadog.android.core.InternalSdkCore
import java.util.concurrent.CancellationException
import java.util.concurrent.ExecutionException
import java.util.concurrent.Future
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

/**
 * Reads the Datadog context with a bounded wait, for callers on the Flutter UI thread.
 *
 * The read is scheduled with [InternalSdkCore.getDatadogContextFuture] on the SDK's single
 * context thread, which also processes RUM events in order. When that thread is backed up,
 * an unbounded wait from the UI thread can exceed the ANR threshold, so this reader waits at
 * most [timeoutMs] for the read.
 *
 * A caller gets the full context only from a read it started and that finished in time.
 * Otherwise it gets the last context read, without user and account information, or `null`
 * if no read has finished yet. User and account changes are applied on the same context
 * thread, so an earlier context may still hold a user or account that has since been
 * cleared.
 *
 * Only one read is pending at a time, so a backed-up context thread doesn't get more reads
 * queued behind it. A caller that arrives while a read is pending gets the fallback without
 * waiting. A pending read belongs to the SDK instance it was scheduled on: if that instance
 * is replaced, the read (which may never run once its executor is shut down) and the last
 * context are dropped.
 */
internal class CoreContextReader(
    private val timeoutMs: Long = DEFAULT_TIMEOUT_MS,
    private val withoutIdentity: (DatadogContext) -> DatadogContext = ::removeUserAndAccount,
    private val currentCore: () -> InternalSdkCore?
) {
    private val lock = Any()

    // Guarded by [lock]: the SDK instance the reads below belong to.
    private var readCore: InternalSdkCore? = null

    // Guarded by [lock]: the latest scheduled read, kept after it finishes.
    private var pendingRead: Future<DatadogContext?>? = null

    @Volatile
    private var lastKnownContext: DatadogContext? = null

    // Any failure to get a fresh context falls back to the last known one.
    @Suppress("SwallowedException")
    fun read(): DatadogContext? {
        val newRead = startReadIfIdle(currentCore()) ?: return fallbackContext()
        return try {
            newRead.get(timeoutMs, TimeUnit.MILLISECONDS).also { keepResultOf(newRead, it) }
        } catch (e: TimeoutException) {
            fallbackContext()
        } catch (e: ExecutionException) {
            fallbackContext()
        } catch (e: CancellationException) {
            fallbackContext()
        } catch (e: InterruptedException) {
            Thread.currentThread().interrupt()
            fallbackContext()
        }
    }

    private fun fallbackContext(): DatadogContext? = lastKnownContext?.let(withoutIdentity)

    // Returns the scheduled read, or `null` if a read is already pending or couldn't be
    // scheduled. Scheduling doesn't block, so holding the lock here is cheap.
    @Suppress("SwallowedException")
    private fun startReadIfIdle(core: InternalSdkCore?): Future<DatadogContext?>? {
        synchronized(lock) {
            if (core !== readCore) {
                readCore = core
                pendingRead = null
                lastKnownContext = null
            }
            val pending = pendingRead
            if (pending != null) {
                if (!pending.isDone) return null
                // Keep the result of a read that finished after its caller stopped waiting.
                try {
                    lastKnownContext = pending.get()
                } catch (e: ExecutionException) {
                    // Keep the earlier context.
                } catch (e: CancellationException) {
                    // Keep the earlier context.
                }
            }
            val future = core?.getDatadogContextFuture(setOf(Feature.RUM_FEATURE_NAME))
            pendingRead = future
            return future
        }
    }

    // Ignores the result if the SDK instance changed while the caller was waiting.
    private fun keepResultOf(read: Future<DatadogContext?>, context: DatadogContext?) {
        synchronized(lock) {
            if (pendingRead === read) lastKnownContext = context
        }
    }

    companion object {
        internal const val DEFAULT_TIMEOUT_MS = 100L

        internal fun removeUserAndAccount(context: DatadogContext): DatadogContext =
            context.copy(userInfo = UserInfo(), accountInfo = null)
    }
}
