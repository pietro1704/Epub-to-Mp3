package com.pietrocode.epubtomp3.flutter_app

import kotlin.math.ceil

internal data class ConversionProgress(val percent: Int, val etaSeconds: Long?)

/** Reads the progress Rust appends to a job's `conversion.log`, ETA included (`render_progress`). */
internal object ConversionProgressLog {
    private val running = Regex(
        """state=running chapter=\S+ completed=\d+ total=\d+ percent=([\d.]+) .*?eta_seconds=(?:None|Some\(([\d.]+)\))"""
    )

    fun latest(log: String): ConversionProgress? {
        val match = log.lineSequence().toList().asReversed().firstNotNullOfOrNull { running.find(it) } ?: return null
        val percent = (match.groupValues[1].toDoubleOrNull() ?: 0.0).toInt().coerceIn(0, 99)
        val eta = match.groupValues[2].toDoubleOrNull()?.takeIf { it > 0 }?.let { ceil(it).toLong() }
        return ConversionProgress(percent, eta)
    }

    fun remainingMinutes(etaSeconds: Long): Int = maxOf(1, ceil(etaSeconds / 60.0).toInt())
}
