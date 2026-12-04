package com.pietrocode.epubtomp3.flutter_app

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class ConversionProgressLogTest {
    private fun line(percent: String, eta: String) =
        "[Rust] unix_ms=1 elapsed_ms=2 since_event_ms=3 state=running chapter=Some(2) completed=2 total=8 " +
            "percent=$percent engine=\"piper\" model_id=\"m\" voice=\"v\" cached_segments=4 eta_seconds=$eta chapter done\n"

    @Test fun readsPercentAndEtaFromTheLatestRunningLine() {
        val log = line("12.4", "Some(600.0)") + line("25.9", "Some(95.2)")
        assertEquals(ConversionProgress(25, 96L), ConversionProgressLog.latest(log))
    }

    @Test fun missingEtaKeepsThePercent() {
        assertEquals(ConversionProgress(7, null), ConversionProgressLog.latest(line("7.0", "None")))
    }

    @Test fun percentNeverReachesOneHundredBeforeTheResult() {
        assertEquals(99, ConversionProgressLog.latest(line("100.0", "None"))?.percent)
    }

    @Test fun logWithoutAProgressLineHasNoSnapshot() {
        assertNull(ConversionProgressLog.latest("[Rust] preparing\n"))
        assertNull(ConversionProgressLog.latest(""))
    }

    @Test fun remainingMinutesRoundUpAndNeverShowZero() {
        assertEquals(1, ConversionProgressLog.remainingMinutes(5))
        assertEquals(2, ConversionProgressLog.remainingMinutes(61))
        assertEquals(10, ConversionProgressLog.remainingMinutes(600))
    }
}
