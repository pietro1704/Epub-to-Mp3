package com.pietrocode.epubtomp3.flutter_app

/**
 * Orders a stop behind a foreground start that Android has not delivered yet.
 *
 * `startForegroundService` obliges the service to call `startForeground`; stopping it before
 * `onStartCommand` ran makes Android kill the whole app. A conversion that ends at once (a book
 * with no readable text) asks for exactly that stop.
 */
internal class ForegroundStartGate {
    private var undelivered = 0
    private var stopWanted = false

    /** A start was handed to Android. */
    @Synchronized fun requested() {
        undelivered += 1
        stopWanted = false
    }

    /** The start never reached Android. */
    @Synchronized fun requestFailed() {
        if (undelivered > 0) undelivered -= 1
        if (undelivered == 0) stopWanted = false
    }

    /** True when the service may be stopped now; false when the stop waits for [entered]. */
    @Synchronized fun stopNow(): Boolean {
        if (undelivered == 0) return true
        stopWanted = true
        return false
    }

    /** The service is in the foreground for one start. True when it must stop itself. */
    @Synchronized fun entered(): Boolean {
        if (undelivered > 0) undelivered -= 1
        val stop = stopWanted
        if (undelivered == 0) stopWanted = false
        return stop
    }
}
