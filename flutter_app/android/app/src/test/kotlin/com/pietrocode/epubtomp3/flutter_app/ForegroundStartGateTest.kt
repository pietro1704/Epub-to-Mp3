package com.pietrocode.epubtomp3.flutter_app

import kotlin.test.Test
import kotlin.test.assertFalse
import kotlin.test.assertTrue

/** A foreground service is never stopped between its start request and its `startForeground`. */
class ForegroundStartGateTest {
    @Test fun aStopBeforeTheServiceEnteredTheForegroundWaitsForIt() {
        val gate = ForegroundStartGate()
        gate.requested()
        assertFalse(gate.stopNow(), "Stopping now makes Android kill the app: startForeground was not called yet")
        assertTrue(gate.entered(), "Once in the foreground the service ends itself")
        assertTrue(gate.stopNow(), "Nothing is pending any more")
    }

    @Test fun aRunningServiceStopsAtOnce() {
        val gate = ForegroundStartGate()
        gate.requested()
        assertFalse(gate.entered())
        assertTrue(gate.stopNow())
    }

    @Test fun aNewJobBeforeTheDeferredStopKeepsTheService() {
        val gate = ForegroundStartGate()
        gate.requested()
        assertFalse(gate.stopNow())
        gate.requested()
        assertFalse(gate.entered(), "The first start must not end the service the second job needs")
        assertFalse(gate.entered())
        assertTrue(gate.stopNow())
    }

    @Test fun twoUndeliveredStartsBothEndWhenTheStopCameLast() {
        val gate = ForegroundStartGate()
        gate.requested()
        gate.requested()
        assertFalse(gate.stopNow())
        assertTrue(gate.entered())
        assertTrue(gate.entered(), "The second delivery would otherwise leave a service with no job")
        assertFalse(gate.entered(), "A later start is a new request")
    }

    @Test fun aStartThatNeverReachedAndroidLeavesNothingPending() {
        val gate = ForegroundStartGate()
        gate.requested()
        gate.requestFailed()
        assertTrue(gate.stopNow())
    }
}
