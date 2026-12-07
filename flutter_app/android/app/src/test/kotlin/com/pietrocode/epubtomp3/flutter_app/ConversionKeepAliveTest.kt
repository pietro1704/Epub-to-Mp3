package com.pietrocode.epubtomp3.flutter_app

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/** The service that keeps a conversion alive is driven by the set of running jobs, never by the UI. */
class ConversionKeepAliveTest {
    @Test fun serviceRunsWhileAnyJobRunsAndStopsWhenTheLastOneEnds() {
        val events = mutableListOf<String>()
        val keepAlive = ConversionKeepAlive(start = { events += "start" }, stop = { events += "stop" })
        keepAlive.jobStarted("a")
        keepAlive.jobStarted("b")
        keepAlive.jobFinished("a")
        assertEquals(listOf("start"), events)
        keepAlive.jobFinished("b")
        assertEquals(listOf("start", "stop"), events)
    }

    @Test fun theSystemTimeoutStopsTheServiceButNeverTheJob() {
        val events = mutableListOf<String>()
        val keepAlive = ConversionKeepAlive(start = { events += "start" }, stop = { events += "stop" })
        keepAlive.jobStarted("a")
        keepAlive.serviceTimedOut()
        assertTrue(keepAlive.hasRunningJobs, "The job is still running after the service timeout")
        keepAlive.appBecameActive()
        assertEquals(listOf("start", "start"), events, "The service is requested again when the app is in front")
        assertFalse(keepAlive.serviceTimeoutPending)
    }

    @Test fun anActivityThatClosesNeverCancelsTheJobs() {
        val cancelled = mutableListOf<String>()
        val keepAlive = ConversionKeepAlive(start = {}, stop = {})
        keepAlive.jobStarted("a")
        keepAlive.activityClosed { cancelled += it }
        assertEquals(emptyList(), cancelled)
        assertTrue(keepAlive.hasRunningJobs)
    }

    @Test
    fun readerStreamingNeverStartsTheConversionNotification() {
        val events = mutableListOf<String>()
        val keepAlive = ConversionKeepAlive(start = { events += "start" }, stop = { events += "stop" })
        keepAlive.jobStarted("stream", presentsNotification = false)
        assertEquals(emptyList<String>(), events, "Listening must not start the conversion foreground service")
        keepAlive.jobFinished("stream")
        assertEquals(emptyList<String>(), events)
        keepAlive.jobStarted("manual")
        keepAlive.jobFinished("manual")
        assertEquals(listOf("start", "stop"), events)
    }
}
