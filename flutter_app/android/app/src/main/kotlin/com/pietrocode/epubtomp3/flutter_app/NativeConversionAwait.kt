package com.pietrocode.epubtomp3.flutter_app

import java.util.concurrent.Future
import java.util.concurrent.TimeUnit
import java.util.concurrent.TimeoutException

/**
 * Waits for a native conversion without ever cancelling it: only the user's Cancel stops a conversion.
 * The wait is sliced so Rust can report whether the job still makes progress; Kotlin only forwards that
 * liveness JSON (`converter_core::conversion_liveness`) for rendering, flagging state changes.
 */
internal object NativeConversionAwait {
    const val LIVENESS_POLL_SECONDS = 30L

    fun <T> await(
        future: Future<T>,
        outputPath: String,
        onLiveness: (json: String, stateChanged: Boolean) -> Unit = { _, _ -> },
        probeLiveness: (outputPath: String) -> String?,
    ): T {
        var reportedState: String? = null
        while (true) {
            try {
                return future.get(LIVENESS_POLL_SECONDS, TimeUnit.SECONDS)
            } catch (_: TimeoutException) {
                val json = probeLiveness(outputPath) ?: continue
                val state = ConversionLivenessJson.state(json) ?: continue
                onLiveness(json, state != reportedState)
                reportedState = state
            }
        }
    }
}

/** Reads Rust's liveness JSON: `state` (`progressing` or `stalled`) and `idle_seconds`. */
internal object ConversionLivenessJson {
    const val STALLED = "stalled"
    private val stateField = Regex(""""state"\s*:\s*"([a-z_]+)"""")
    private val reasonField = Regex(""""reason"\s*:\s*"([a-z_]+)"""")
    private val actionsField = Regex(""""actions"\s*:\s*\[([^\]]*)\]""")
    private val idleField = Regex(""""idle_seconds"\s*:\s*(\d+)""")

    fun state(json: String): String? = stateField.find(json)?.groupValues?.get(1)

    fun isStalled(json: String): Boolean = state(json) == STALLED

    /** Rust's reason a job needs attention (`no_progress`), null while it progresses. */
    fun reason(json: String): String? = reasonField.find(json)?.groupValues?.get(1)

    /** Whether Rust offers the user [action] (`keep_waiting`, `cancel`) for this job. */
    fun offers(json: String, action: String): Boolean =
        actionsField.find(json)?.groupValues?.get(1)?.contains("\"$action\"") == true

    /** Whole minutes without progress, at least 1 for a stalled job. */
    fun idleMinutes(json: String): Int =
        maxOf(1, ((idleField.find(json)?.groupValues?.get(1)?.toLongOrNull() ?: 0L) / 60).toInt())
}
