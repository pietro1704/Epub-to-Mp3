package com.pietrocode.epubtomp3.flutter_app

/**
 * Tracks the running conversions and keeps one foreground service alive for them.
 *
 * A background conversion is never cancelled without the user's consent: the activity closing, the
 * app leaving the foreground and the service's system timeout never call into native cancellation.
 * Only the user's Cancel action does (`cancelConversion` on the method channel).
 */
internal class ConversionKeepAlive(private val start: () -> Unit, private val stop: () -> Unit) {
    private val running = linkedSetOf<String>()
    var serviceTimeoutPending = false
        private set

    @get:Synchronized val hasRunningJobs: Boolean get() = running.isNotEmpty()

    /** [presentsNotification] is false for reader streaming: listening has its own playback notification. */
    @Synchronized fun jobStarted(id: String, presentsNotification: Boolean = true) {
        if (!presentsNotification) return
        val first = running.isEmpty()
        running += id
        if (first) start()
    }

    @Synchronized fun jobFinished(id: String) {
        if (running.remove(id) && running.isEmpty()) {
            serviceTimeoutPending = false
            stop()
        }
    }

    /** Android 15 ends a data-sync foreground service after its budget; the job keeps going. */
    @Synchronized fun serviceTimedOut() { serviceTimeoutPending = true }

    /** In the foreground again the service can be started anew, which resets the system budget. */
    @Synchronized fun appBecameActive() {
        if (serviceTimeoutPending && running.isNotEmpty()) {
            serviceTimeoutPending = false
            start()
        }
    }

    /** The activity is closing. Jobs continue in the process; `cancel` is deliberately never called. */
    @Suppress("UNUSED_PARAMETER") fun activityClosed(cancel: (String) -> Unit) = Unit
}
