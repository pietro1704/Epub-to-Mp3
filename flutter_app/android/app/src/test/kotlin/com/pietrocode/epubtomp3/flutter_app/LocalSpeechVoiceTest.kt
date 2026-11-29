package com.pietrocode.epubtomp3.flutter_app

import kotlin.test.Test
import kotlin.test.assertEquals
import kotlin.test.assertNull

class LocalSpeechVoiceTest {
    @Test fun choosesInstalledExactLocaleOnly() {
        val voices = listOf(
            LocalSpeechVoice("network", "pt-BR", true),
            LocalSpeechVoice("portugal", "pt-PT", false),
            LocalSpeechVoice("brazil", "pt-BR", false),
        )
        assertEquals("brazil", selectLocalSpeechVoice(voices, "pt_BR"))
        assertNull(selectLocalSpeechVoice(voices.take(2), "pt-BR"))
    }

    @Test fun selectionIsStableAndNeverDownloadsVoice() {
        val voices = listOf(LocalSpeechVoice("z", "en-US", false), LocalSpeechVoice("a", "en-US", false))
        assertEquals("a", selectLocalSpeechVoice(voices, "en-US"))
        assertEquals("a", selectLocalSpeechVoice(voices.reversed(), "en-US"))
        assertNull(selectLocalSpeechVoice(emptyList(), "pt-BR"))
        assertNull(selectLocalSpeechVoice(listOf(LocalSpeechVoice("missing", "pt-BR", false, installed = false)), "pt-BR"))
    }

    @Test fun prefersLowerAdvertisedLatencyBeforeVoiceName() {
        val voices = listOf(LocalSpeechVoice("a", "pt-BR", false, latency = 500), LocalSpeechVoice("z", "pt-BR", false, latency = 100))
        assertEquals("z", selectLocalSpeechVoice(voices, "pt-BR"))
    }

    @Test fun bareLanguagesPreferDefaultRegionButKeepSameLanguageFallback() {
        val voices = listOf(LocalSpeechVoice("portugal", "pt-PT", false, latency = 100), LocalSpeechVoice("brazil", "pt-BR", false, latency = 500))
        assertEquals("brazil", selectLocalSpeechVoice(voices, "pt"))
        assertEquals("portugal", selectLocalSpeechVoice(voices.take(1), "pt"))
        assertNull(selectLocalSpeechVoice(voices.take(1), "pt-BR"))
        assertNull(selectLocalSpeechVoice(voices, "en"))
    }

    @Test fun keepsDefaultEngineWhenItHasAnOfflineVoice() {
        val engines = listOf(
            SpeechEngineVoices("samsung", listOf(LocalSpeechVoice("s", "pt-BR", false))),
            SpeechEngineVoices("google", listOf(LocalSpeechVoice("g", "pt-BR", false))),
        )
        assertEquals(SpeechEngineChoice("samsung", "s"), chooseSpeechEngine("samsung", engines, "pt-BR"))
    }

    @Test fun fallsBackToInstalledEngineWithOfflineVoice() {
        val engines = listOf(
            SpeechEngineVoices("samsung", listOf(LocalSpeechVoice("n", "pt-BR", true))),
            SpeechEngineVoices("google", listOf(LocalSpeechVoice("g", "pt-BR", false))),
        )
        assertEquals(SpeechEngineChoice("google", "g"), chooseSpeechEngine("samsung", engines, "pt-BR"))
        assertNull(chooseSpeechEngine("samsung", engines.take(1), "pt-BR"))
    }

    @Test fun failureReasonNamesEnginesAndAction() {
        val reason = noOfflineVoiceReason("pt-BR", "samsung", listOf("samsung", "google"))
        assertEquals(true, reason.contains("pt-BR") && reason.contains("samsung") && reason.contains("google") && reason.contains("Install"))
    }

    @Test fun neverPicksLowQualityWhenBetterExists() {
        val voices = listOf(
            LocalSpeechVoice("a-low", "pt-BR", false, latency = 100, quality = 200),
            LocalSpeechVoice("z-high", "pt-BR", false, latency = 500, quality = 400),
            LocalSpeechVoice("m-normal", "pt-BR", false, latency = 100, quality = 300),
        )
        assertEquals("z-high", selectLocalSpeechVoice(voices, "pt-BR"))
        assertEquals("z-high", selectLocalSpeechVoice(voices.reversed(), "pt-BR"))
        assertEquals("m-normal", selectLocalSpeechVoice(voices.filter { it.name != "z-high" }, "pt-BR"))
        assertEquals("a-low", selectLocalSpeechVoice(voices.take(1), "pt-BR"))
    }

    @Test fun qualityBeatsRegionPreferenceOnlyWithinTheRequestedRegion() {
        val voices = listOf(
            LocalSpeechVoice("portugal-high", "pt-PT", false, quality = 500),
            LocalSpeechVoice("brazil-normal", "pt-BR", false, quality = 300),
        )
        assertEquals("brazil-normal", selectLocalSpeechVoice(voices, "pt"))
    }
}
