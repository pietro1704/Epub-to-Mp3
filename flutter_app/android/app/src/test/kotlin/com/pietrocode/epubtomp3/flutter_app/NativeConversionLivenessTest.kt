package com.pietrocode.epubtomp3.flutter_app

import java.util.concurrent.Future
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException
import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertNull
import kotlin.test.assertTrue

class NativeConversionLivenessTest {
    private class SlicedFuture(private var slices: Int) : Future<String> {
        var cancelled = false
        override fun get(timeout: Long, unit: TimeUnit): String {
            if (slices-- > 0) throw TimeoutException("still running")
            return "done"
        }
        override fun get(): String = error("An unbounded native wait is forbidden")
        override fun cancel(mayInterruptIfRunning: Boolean): Boolean { cancelled = true; return true }
        override fun isCancelled(): Boolean = cancelled
        override fun isDone(): Boolean = false
    }

    private fun liveness(state: String, idle: Int) = """{"state":"$state","idle_seconds":$idle,"stall_after_seconds":600}"""

    @Test fun stallAndRecoveryAreForwardedAsStateChangesWithoutCancellingTheJob() {
        val probes = ArrayDeque(listOf(
            liveness("progressing", 30), liveness("stalled", 600), liveness("stalled", 630), liveness("progressing", 2),
        ))
        val future = SlicedFuture(4)
        val forwarded = mutableListOf<Pair<String?, Boolean>>()
        val result = NativeConversionAwait.await(future, "job-output", { json, changed ->
            forwarded += ConversionLivenessJson.state(json) to changed
        }) { probes.removeFirst() }
        assertEquals("done", result)
        assertFalse(future.cancelled)
        assertEquals<List<Pair<String?, Boolean>>>(
            listOf("progressing" to true, "stalled" to true, "stalled" to false, "progressing" to true),
            forwarded,
        )
    }

    @Test fun anUnavailableLivenessProbeKeepsWaiting() {
        val future = SlicedFuture(3)
        var forwarded = 0
        assertEquals("done", NativeConversionAwait.await(future, "job-output", { _, _ -> forwarded++ }) { null })
        assertEquals(0, forwarded)
        assertFalse(future.cancelled)
    }

    @Test fun livenessJsonNamesStateAndWholeIdleMinutes() {
        val stalled = liveness("stalled", 905)
        assertTrue(ConversionLivenessJson.isStalled(stalled))
        assertEquals(15, ConversionLivenessJson.idleMinutes(stalled))
        assertEquals(1, ConversionLivenessJson.idleMinutes(liveness("stalled", 20)))
        assertFalse(ConversionLivenessJson.isStalled(liveness("progressing", 0)))
        assertNull(ConversionLivenessJson.state("{}"))
    }

    @Test fun aStalledJobExposesRustsReasonAndTheUserActions() {
        val stalled = """{"state":"stalled","idle_seconds":900,"stall_after_seconds":600,"reason":"no_progress","actions":["keep_waiting","cancel"]}"""
        assertEquals("no_progress", ConversionLivenessJson.reason(stalled))
        assertTrue(ConversionLivenessJson.offers(stalled, "cancel"))
        assertTrue(ConversionLivenessJson.offers(stalled, "keep_waiting"))
        val healthy = """{"state":"progressing","idle_seconds":5,"stall_after_seconds":600,"reason":null,"actions":[]}"""
        assertNull(ConversionLivenessJson.reason(healthy))
        assertFalse(ConversionLivenessJson.offers(healthy, "cancel"))
    }
}
