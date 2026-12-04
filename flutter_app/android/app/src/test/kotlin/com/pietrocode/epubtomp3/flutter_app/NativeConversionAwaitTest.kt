package com.pietrocode.epubtomp3.flutter_app

import java.util.concurrent.Future
import java.util.concurrent.CancellationException
import java.util.concurrent.ExecutionException
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFailsWith
import kotlin.test.assertSame
import kotlin.test.assertTrue

class NativeConversionAwaitTest {
    /** Native work that finishes after [workSeconds] of total waiting, however the wait is sliced. */
    private open class ElapsingFuture(private var workSeconds: Long) : Future<String> {
        val cancellations = mutableListOf<Boolean>()

        override fun get(timeout: Long, unit: TimeUnit): String {
            assertEquals(TimeUnit.SECONDS, unit, "The JNI wait must use explicit seconds")
            assertTrue(timeout > 0, "Each native wait slice must stay finite and positive")
            if (timeout < workSeconds) {
                workSeconds -= timeout
                throw TimeoutException("Native work is still running")
            }
            return "native result"
        }

        override fun get(): String = error("An unbounded native wait is forbidden")
        override fun cancel(mayInterruptIfRunning: Boolean): Boolean {
            cancellations += mayInterruptIfRunning
            return true
        }
        override fun isCancelled(): Boolean = cancellations.isNotEmpty()
        override fun isDone(): Boolean = false
    }

    @Test fun conversionLongerThanTheFormerHourIsNeverCancelledEvenWhileRustReportsItStalled() {
        val future = ElapsingFuture(4 * 3600)
        val probed = mutableListOf<String>()
        val result = NativeConversionAwait.await(future, "slow-output") { output ->
            probed += output
            """{"state":"stalled","idle_seconds":900,"stall_after_seconds":600}"""
        }
        assertEquals("native result", result)
        assertEquals(emptyList(), future.cancellations, "Only the user's Cancel may stop a conversion")
        assertTrue(probed.isNotEmpty() && probed.all { it == "slow-output" }, "Rust is asked about the same output")
    }

    @Test fun healthyLegacyDeviceConversionCanFinishBeyondTheFormerFifteenMinuteLimit() {
        val future = ElapsingFuture(1100)
        assertEquals("native result", NativeConversionAwait.await(future, "healthy-output") {
            """{"state":"progressing","idle_seconds":3,"stall_after_seconds":600}"""
        })
        assertEquals(emptyList(), future.cancellations)
    }

    @Test fun nativeFailurePropagatesWithoutTimeoutWrappingOrCancellation() {
        val failure = ExecutionException(IllegalStateException("native failure"))
        val future = object : ElapsingFuture(0) {
            override fun get(timeout: Long, unit: TimeUnit): String = throw failure
        }
        val error = assertFailsWith<ExecutionException> {
            NativeConversionAwait.await(future, "failed-output") { error("A native failure needs no liveness probe") }
        }
        assertSame(failure, error)
        assertEquals(emptyList(), future.cancellations)
    }

    @Test fun cancellationPropagatesWithoutBeingReclassifiedAsTimeout() {
        val cancelled = CancellationException("request cancelled")
        val future = object : ElapsingFuture(0) {
            override fun get(timeout: Long, unit: TimeUnit): String = throw cancelled
        }
        val error = assertFailsWith<CancellationException> {
            NativeConversionAwait.await(future, "cancelled-output") { error("Cancellation must not be repeated") }
        }
        assertSame(cancelled, error)
    }
}
