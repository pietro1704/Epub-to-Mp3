package com.pietrocode.epubtomp3.flutter_app

/**
 * Tracks the running conversions, keeps one CPU wake lock while any conversion
 * (streaming or manual) runs, and keeps one foreground service alive for manual
 * conversions that present a progress notification.
 *
 * A background conversion is never cancelled without the user's consent: the activity closing, the
 * app leaving the foreground and the service's system timeout never call into native cancellation.
 * Only the user's Cancel action does (`cancelConversion` on the method channel).
 */
internal class ConversionKeepAlive(
    private val start: () -> Unit,
    private val stop: () -> Unit,
    private val acquireWakeLock: () -> Unit = {},
    private val releaseWakeLock: () -> Unit = {},
) {
    private val allRunning = linkedSetOf<String>()
    private val notifiedRunning = linkedSetOf<String>()
    var serviceTimeoutPending = false
        private set

    @get:Synchronized val hasRunningJobs: Boolean get() = allRunning.isNotEmpty()

    /** [presentsNotification] is false for reader streaming: listening has its own playback notification. */
    @Synchronized fun jobStarted(id: String, presentsNotification: Boolean = true) {
        val firstAny = allRunning.isEmpty()
        allRunning += id
        if (firstAny) acquireWakeLock()
        if (!presentsNotification) return
        val firstNotified = notifiedRunning.isEmpty()
        notifiedRunning += id
        if (firstNotified) start()
    }

    @Synchronized fun jobFinished(id: String) {
        if (notifiedRunning.remove(id) && notifiedRunning.isEmpty()) {
            serviceTimeoutPending = false
            stop()
        }
        if (allRunning.remove(id) && allRunning.isEmpty()) {
            releaseWakeLock()
        }
    }

    /** Android 15 ends a data-sync foreground service after its budget; the job keeps going. */
    @Synchronized fun serviceTimedOut() { serviceTimeoutPending = true }

    /** In the foreground again the service can be started anew, which resets the system budget. */
    @Synchronized fun appBecameActive() {
        if (serviceTimeoutPending && notifiedRunning.isNotEmpty()) {
            serviceTimeoutPending = false
            start()
        }
    }

    /** The activity is closing. Jobs continue in the process; `cancel` is deliberately never called. */
    @Suppress("UNUSED_PARAMETER") fun activityClosed(cancel: (String) -> Unit) = Unit
}
