//! Versioned synthesis seam shared by native adapters and browser bindings.
//!
//! Preparation never installs assets. A session pins the resolved identity;
//! cancellation and generation replacement reject late audio before publication.
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

pub const CONTRACT_VERSION: u32 = 2;
/// Revision of the built-in native synthesis runtimes, published as
/// `ProviderDescriptor::revision` and recorded in `ResolvedIdentity::runtime_revision`.
///
/// It is part of persisted audio identity: the segment cache key, the chapter
/// request key, completion receipts and output manifests all carry it. It is
/// therefore deliberately independent of the package version, so a product
/// release never invalidates audio users already synthesized. The value is the
/// workspace version that was in effect when this constant replaced
/// `CARGO_PKG_VERSION`; change it only when a native runtime change makes
/// previously synthesized audio unsuitable for reuse.
pub const NATIVE_RUNTIME_REVISION: &str = "0.1.0";
/// Synthesis behaviour of the Piper engines (native and browser), part of the Piper audio
/// identity only. Bump it when a change to piper-rs or the browser phonemizer alters the audio of
/// unchanged text, so segments and chapters cached by the older behaviour are not reused. It is
/// independent of `NATIVE_RUNTIME_REVISION`, which keeps the other providers' audio valid.
/// 2: the lead space (#2301) and the edge trim (#2283) stopped dropping short opening words.
pub const PIPER_SYNTHESIS_REVISION: &str = "piper-synthesis/2";
pub const MAX_SEGMENT_BYTES: usize = 16 * 1024 * 1024;
mod recovery;
pub use recovery::RecoveryAttempt;
mod catalog;
pub use catalog::{builtin_descriptors, catalog_json, manual_catalog_json, runtime_for};
mod registry;
pub use registry::TtsRegistry;
mod text;
#[cfg(test)]
pub(crate) use text::segment_text_protecting;
pub(crate) use text::{
    is_abbreviation, plan_text_with_headings, SourceTextSegment, TEXT_PLANNER_PROFILE,
};
pub use text::{segment_narration, segment_text, NarrationSegment};
mod listening;
pub use listening::{ListeningPlan, ListeningPosition, PlaybackFeedback};

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(tag = "encoding", rename_all = "snake_case", deny_unknown_fields)]
pub enum AudioFormat {
    Mp3,
    WavPcm16,
    Pcm16 { sample_rate: u32, channels: u16 },
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SessionSelection {
    pub version: u32,
    pub provider: String,
    pub runtime: String,
    pub model_id: Option<String>,
    pub model_revision: Option<String>,
    pub voice: Option<String>,
    #[serde(default)]
    pub options: BTreeMap<String, String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ResolvedIdentity {
    pub selection: SessionSelection,
    pub runtime_revision: String,
    pub artifacts: BTreeMap<String, String>,
    /// Opaque platform voices cannot safely participate in persistent cache reuse.
    pub reusable: bool,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct SynthesisReceipt {
    pub version: u32,
    #[serde(default)]
    pub session_id: String,
    pub source_index: usize,
    pub segment_index: usize,
    pub identity: ResolvedIdentity,
    pub format: AudioFormat,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub fallback_cause: Option<TtsFailure>,
}

pub fn new_session_id() -> String {
    #[cfg(not(target_arch = "wasm32"))]
    {
        format!("{:032x}", rand::random::<u128>())
    }
    #[cfg(target_arch = "wasm32")]
    {
        static SEQUENCE: std::sync::atomic::AtomicU32 = std::sync::atomic::AtomicU32::new(0);
        format!(
            "{:x}-{:x}-{:x}",
            js_sys::Date::now() as u64,
            (js_sys::Math::random() * u64::MAX as f64) as u64,
            SEQUENCE.fetch_add(1, std::sync::atomic::Ordering::Relaxed)
        )
    }
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TtsCapabilities {
    pub audio_formats: Vec<AudioFormat>,
    pub languages: Vec<String>,
    pub voices: Vec<String>,
    pub voice_selection: bool,
    /// Adapters validate option values during preparation; unknown keys fail here.
    pub configurable_options: Vec<String>,
    pub max_text_chars: usize,
    pub cancellation: CancellationCapability,
    pub streaming: bool,
    pub audio_bytes: bool,
    pub online: bool,
}
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum CancellationCapability {
    Cooperative,
    AfterCall,
    TerminateWorker,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct ProviderDescriptor {
    pub provider: String,
    pub runtime: String,
    pub revision: String,
    pub targets: Vec<String>,
    pub capabilities: TtsCapabilities,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum FailureKind {
    Unavailable,
    InvalidSelection,
    InvalidAudio,
    Synthesis,
    RateLimited,
    Cancelled,
    Replaced,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TtsFailure {
    pub kind: FailureKind,
    pub message: String,
    pub retry_after_ms: Option<u64>,
}
impl TtsFailure {
    pub fn new(kind: FailureKind, message: impl Into<String>) -> Self {
        Self {
            kind,
            message: message.into(),
            retry_after_ms: None,
        }
    }
    pub fn terminal(&self) -> bool {
        matches!(self.kind, FailureKind::Cancelled | FailureKind::Replaced)
    }
}
impl std::fmt::Display for TtsFailure {
    fn fmt(&self, formatter: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        formatter.write_str(&self.message)
    }
}
impl std::error::Error for TtsFailure {}

pub struct SynthesisContext<'a> {
    pub language: &'a str,
    pub cancelled: &'a (dyn Fn() -> bool + Sync),
    pub replaced: &'a (dyn Fn() -> bool + Sync),
}
impl SynthesisContext<'_> {
    pub fn check(&self) -> Result<(), TtsFailure> {
        if (self.cancelled)() {
            Err(TtsFailure::new(
                FailureKind::Cancelled,
                "Conversion cancelled",
            ))
        } else if (self.replaced)() {
            Err(TtsFailure::new(
                FailureKind::Replaced,
                "Playback window changed",
            ))
        } else {
            Ok(())
        }
    }
}

/// A bounded sink prevents an adapter from publishing unvalidated audio directly.
pub struct AudioSink {
    format: AudioFormat,
    bytes: Vec<u8>,
    limit: usize,
    silence: crate::tts_preferences::SilenceTrim,
}
impl AudioSink {
    pub fn new(format: AudioFormat, limit: usize) -> Self {
        Self {
            format,
            bytes: Vec::new(),
            limit: limit.min(MAX_SEGMENT_BYTES),
            silence: Default::default(),
        }
    }
    /// The silence level applied when the sink is encoded (default: off).
    pub fn with_silence_trim(mut self, silence: crate::tts_preferences::SilenceTrim) -> Self {
        self.silence = silence;
        self
    }
    pub fn write(&mut self, bytes: &[u8]) -> Result<(), TtsFailure> {
        if bytes.len() > self.limit.saturating_sub(self.bytes.len()) {
            return Err(TtsFailure::new(
                FailureKind::InvalidAudio,
                "Segment audio exceeds its byte limit",
            ));
        }
        self.bytes.extend_from_slice(bytes);
        Ok(())
    }
    pub fn into_mp3(self) -> Result<Vec<u8>, TtsFailure> {
        normalize_with_compaction(&self.format, &self.bytes, Some(self.silence))
    }
    /// [`Self::into_mp3`] plus the sentence marks a WAV engine may carry.
    /// Provider MP3 is decoded once here, at the trust boundary; PCM and WAV are
    /// encoded by this crate, whose output is bound-checked while it is collected.
    pub(crate) fn into_marked_mp3(
        self,
    ) -> Result<
        (
            crate::pcm::ValidatedMp3,
            Vec<crate::speech_alignment::SentenceMark>,
        ),
        TtsFailure,
    > {
        if self.format == AudioFormat::WavPcm16 && self.bytes.len() <= MAX_SEGMENT_BYTES {
            return crate::pcm::encode_speech_wav_marked_mp3(&self.bytes, self.silence)
                .map(|(bytes, marks)| (crate::pcm::ValidatedMp3::encoded(bytes), marks))
                .map_err(|message| TtsFailure::new(FailureKind::InvalidAudio, message));
        }
        self.into_mp3()
            .map(|bytes| (crate::pcm::ValidatedMp3::encoded(bytes), Vec::new()))
    }
}

pub fn normalize_audio(format: &AudioFormat, bytes: &[u8]) -> Result<Vec<u8>, TtsFailure> {
    normalize_with_compaction(format, bytes, None)
}

fn normalize_with_compaction(
    format: &AudioFormat,
    bytes: &[u8],
    compact: Option<crate::tts_preferences::SilenceTrim>,
) -> Result<Vec<u8>, TtsFailure> {
    let invalid = |message| TtsFailure::new(FailureKind::InvalidAudio, message);
    let encode = |wav: &[u8]| {
        if let Some(level) = compact {
            crate::pcm::encode_speech_wav_mp3(wav, level)
        } else {
            crate::pcm::encode_wav_mp3(wav)
        }
    };
    if bytes.len() > MAX_SEGMENT_BYTES {
        return Err(invalid("Segment audio exceeds its byte limit".into()));
    }
    match format {
        AudioFormat::Mp3 => {
            crate::pcm::validate_mp3(bytes).map_err(invalid)?;
            Ok(bytes.to_vec())
        }
        AudioFormat::WavPcm16 => encode(bytes).map_err(invalid),
        AudioFormat::Pcm16 {
            sample_rate,
            channels,
        } => {
            if *channels != 1
                || !(8_000..=96_000).contains(sample_rate)
                || bytes.is_empty()
                || bytes.len() % 2 != 0
            {
                return Err(invalid(
                    "Expected mono signed 16-bit PCM at 8–96 kHz".into(),
                ));
            }
            let mut wav = Vec::with_capacity(bytes.len() + 44);
            wav.extend_from_slice(b"RIFF");
            wav.extend_from_slice(&(36 + bytes.len() as u32).to_le_bytes());
            wav.extend_from_slice(b"WAVEfmt \x10\0\0\0\x01\0\x01\0");
            wav.extend_from_slice(&sample_rate.to_le_bytes());
            wav.extend_from_slice(&(sample_rate * 2).to_le_bytes());
            wav.extend_from_slice(b"\x02\0\x10\0data");
            wav.extend_from_slice(&(bytes.len() as u32).to_le_bytes());
            wav.extend_from_slice(bytes);
            encode(&wav).map_err(invalid)
        }
    }
}

/// Where a moment of the PCM given to [`encode_pcm_f32`] is heard in its MP3.
pub fn encoded_mark_seconds(pcm_seconds: f64) -> f64 {
    crate::pcm::encoded_stream_seconds(pcm_seconds, 24_000)
}

pub fn encode_pcm_f32(samples: &[f32], sample_rate: u32) -> Result<Vec<u8>, TtsFailure> {
    if samples.len() > MAX_SEGMENT_BYTES / 2 || samples.iter().any(|sample| !sample.is_finite()) {
        return Err(TtsFailure::new(
            FailureKind::InvalidAudio,
            "Invalid or unbounded float PCM",
        ));
    }
    let pcm: Vec<_> = samples
        .iter()
        .flat_map(|sample| ((sample.clamp(-1.0, 1.0) * i16::MAX as f32) as i16).to_le_bytes())
        .collect();
    normalize_audio(
        &AudioFormat::Pcm16 {
            sample_rate,
            channels: 1,
        },
        &pcm,
    )
}

pub trait TtsProvider: Send + Sync {
    fn descriptor(&self) -> ProviderDescriptor;
    /// Catalog adapters use the shared contract. Native adapters may also
    /// validate explicitly supplied local models through their own model seam.
    fn validate_selection(
        &self,
        selection: &SessionSelection,
        language: &str,
    ) -> Result<(), TtsFailure> {
        selection.validate(&self.descriptor(), language)
    }
    fn prepare(
        &self,
        selection: &SessionSelection,
        language: &str,
    ) -> Result<Box<dyn TtsSession>, TtsFailure>;
}
pub trait TtsSession: Send {
    fn identity(&self) -> &ResolvedIdentity;
    fn synthesize(
        &mut self,
        text: &str,
        context: &SynthesisContext<'_>,
        sink: &mut AudioSink,
    ) -> Result<(), TtsFailure>;
}

/// Order-independent, versioned material for hashing at a persistence adapter.
/// The source includes the exact chapter/range and normalized text identity.
pub fn cache_material(
    source: &str,
    text_revision: &str,
    identity: &ResolvedIdentity,
    format: &AudioFormat,
    silence: crate::tts_preferences::SilenceTrim,
) -> Result<String, TtsFailure> {
    if !identity.reusable {
        return Err(TtsFailure::new(
            FailureKind::Unavailable,
            "Resolved voice identity is not reusable",
        ));
    }
    let material = (
        CONTRACT_VERSION,
        crate::speech_silence::profile(silence),
        source,
        text_revision,
        identity,
        format,
    );
    if identity.selection.provider == "piper" {
        return serde_json::to_string(&(material, PIPER_SYNTHESIS_REVISION))
            .map_err(|error| TtsFailure::new(FailureKind::InvalidSelection, error.to_string()));
    }
    serde_json::to_string(&material)
        .map_err(|error| TtsFailure::new(FailureKind::InvalidSelection, error.to_string()))
}

/// Canonical request identity used by native and WASM persistence adapters.
pub fn request_cache_material(
    source: &str,
    language: Option<&str>,
    preferences: &crate::tts_preferences::TtsPreferences,
    identities: &[String],
) -> Result<String, TtsFailure> {
    serde_json::to_string(&(
        CONTRACT_VERSION,
        "text-v1",
        crate::speech_silence::profile(preferences.silence_trim),
        source,
        language,
        PreferenceIdentity::new(preferences),
        identities,
    ))
    .map_err(|error| TtsFailure::new(FailureKind::InvalidSelection, error.to_string()))
}

/// The preferences as they appear in request cache material. The wire format omits the
/// *current* default silence level, which changed from `light` to `off` on 2026-12-03; the
/// cache identity must not follow that, or every cached chapter of an unchanged level would be
/// discarded. It keeps the historical shape instead: `light` is absent and every other level,
/// `off` included, is written explicitly. Levels still produce different keys, because each
/// level also contributes its own processing profile to the material.
#[derive(Serialize)]
struct PreferenceIdentity {
    #[serde(flatten)]
    preferences: crate::tts_preferences::TtsPreferences,
    #[serde(skip_serializing_if = "Option::is_none")]
    silence_trim: Option<crate::tts_preferences::SilenceTrim>,
    #[serde(skip_serializing_if = "Option::is_none")]
    punctuation_profile: Option<&'static str>,
}

impl PreferenceIdentity {
    fn new(preferences: &crate::tts_preferences::TtsPreferences) -> Self {
        use crate::tts_preferences::SilenceTrim;
        let level = preferences.silence_trim;
        Self {
            preferences: crate::tts_preferences::TtsPreferences {
                // The wire default is skipped, so the level is written only below.
                silence_trim: SilenceTrim::default(),
                punctuation_narration: Default::default(),
                language_voices: Default::default(),
                ..preferences.clone()
            },
            silence_trim: (level != SilenceTrim::Light).then_some(level),
            punctuation_profile: preferences.punctuation_narration.profile(),
        }
    }
}

#[cfg(test)]
mod tests;

#[cfg(test)]
mod speech_silence_tests;

#[cfg(test)]
mod configured_recovery_tests;
