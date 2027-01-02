package com.pietrocode.epubtomp3.flutter_app

/**
 * Orders a stop behind a foreground start that Android has not delivered yet.
 *
 * `startForegroundService` obliges the service to call `startForeground`; stopping it before
 * `onStartCommand` ran makes Android kill the whole app. A conversion that ends at once (a book
 * with no readable text) asks for exactly that stop.
 */
internal class ForegroundStartGate {
    /** A start was handed to Android. */
    @Synchronized fun requested() = Unit

    /** The start never reached Android. */
    @Synchronized fun requestFailed() = Unit

    /** True when the service may be stopped now; false when the stop waits for [entered]. */
    @Synchronized fun stopNow(): Boolean = true

    /** The service is in the foreground for one start. True when it must stop itself. */
    @Synchronized fun entered(): Boolean = false
}
