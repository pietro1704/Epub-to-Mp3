mod edges;
mod marks;
mod model;
mod model_config;
mod pauses;
pub mod threads;

use std::collections::HashMap;
use std::fs::File;
use std::path::Path;

use espeak_rs::text_to_phonemes;
use ort::session::Session;
use serde_json;

use model::infer;
pub use model::ModelConfig;
pub use pauses::PunctuationPauses;

#[derive(Debug)]
pub enum PiperError {
    FailedToLoadResource(String),
    PhonemizationError(String),
    InferenceError(String),
}

impl std::fmt::Display for PiperError {
    fn fmt(&self, f: &mut std::fmt::Formatter<'_>) -> std::fmt::Result {
        match self {
            Self::FailedToLoadResource(msg) => write!(f, "Failed to load resource: {}", msg),
            Self::PhonemizationError(msg) => write!(f, "Phonemization error: {}", msg),
            Self::InferenceError(msg) => write!(f, "Inference error: {}", msg),
        }
    }
}

impl std::error::Error for PiperError {}

pub type PiperResult<T> = Result<T, PiperError>;

fn load_session(model_path: &Path) -> PiperResult<Session> {
    let failed = |e: String| {
        PiperError::FailedToLoadResource(format!(
            "Failed to load model `{}`: {}",
            model_path.display(),
            e
        ))
    };
    let builder = || {
        let builder = Session::builder().map_err(|e| {
            PiperError::FailedToLoadResource(format!("Failed to create session builder: {}", e))
        })?;
        match threads::detected_threads() {
            // A refused setting keeps the runtime default instead of failing the load.
            Some(count) => Ok(builder
                .clone()
                .with_intra_threads(count)
                .unwrap_or(builder)),
            None => Ok(builder),
        }
    };
    let bytes = marks::read_model(model_path).map_err(|e| failed(e.to_string()))?;
    if marks::has_duration_node(&bytes) {
        let patched = marks::with_duration_output(bytes);
        // Any refusal falls back to the untouched file: marks are optional, speech is not.
        if let Ok(session) = builder()?.commit_from_memory(&patched) {
            return Ok(session);
        }
    }
    builder()?
        .commit_from_file(model_path)
        .map_err(|e| failed(e.to_string()))
}

pub struct Piper {
    config: ModelConfig,
    session: Session,
    pauses: PunctuationPauses,
}

impl Piper {
    pub fn new(model_path: &Path, config_path: &Path) -> PiperResult<Self> {
        let file = File::open(config_path).map_err(|e| {
            PiperError::FailedToLoadResource(format!(
                "Failed to open config `{}`: {}",
                config_path.display(),
                e
            ))
        })?;
        let config: ModelConfig = serde_json::from_reader(file).map_err(|e| {
            PiperError::FailedToLoadResource(format!("Failed to parse config: {}", e))
        })?;
        let session = load_session(model_path)?;
        Ok(Self::from_session(session, config))
    }

    pub fn from_session(session: Session, config: ModelConfig) -> Self {
        Self {
            session,
            config,
            pauses: PunctuationPauses::DEFAULT,
        }
    }

    /// Silence inserted after punctuation. Defaults to [`PunctuationPauses::DEFAULT`].
    pub fn with_punctuation_pauses(mut self, pauses: PunctuationPauses) -> Self {
        self.pauses = pauses;
        self
    }

    /// Synthesize speech from text or phonemes.
    ///
    /// Returns `(samples, sample_rate)` where samples are f32 PCM audio.
    pub fn create(
        &mut self,
        text: &str,
        is_phonemes: bool,
        speaker_id: Option<i64>,
        length_scale: Option<f32>,
        noise_scale: Option<f32>,
        noise_w: Option<f32>,
    ) -> PiperResult<(Vec<f32>, u32)> {
        self.create_cancellable(
            text,
            is_phonemes,
            speaker_id,
            length_scale,
            noise_scale,
            noise_w,
            &|| false,
        )
    }

    /// Cooperatively cancel inference and reject results from an expired request.
    /// Phonemization is synchronous; cancellation is checked on both sides of it.
    pub fn create_cancellable(
        &mut self,
        text: &str,
        is_phonemes: bool,
        speaker_id: Option<i64>,
        length_scale: Option<f32>,
        noise_scale: Option<f32>,
        noise_w: Option<f32>,
        cancelled: &(dyn Fn() -> bool + Sync),
    ) -> PiperResult<(Vec<f32>, u32)> {
        self.create_marked(
            text,
            is_phonemes,
            speaker_id,
            length_scale,
            noise_scale,
            noise_w,
            cancelled,
        )
        .map(|(samples, rate, _)| (samples, rate))
    }

    /// [`Self::create_cancellable`] plus `(text scalar offset, audio seconds)` where each
    /// later sentence starts. Empty for phoneme input and voices without durations.
    pub fn create_marked(
        &mut self,
        text: &str,
        is_phonemes: bool,
        speaker_id: Option<i64>,
        length_scale: Option<f32>,
        noise_scale: Option<f32>,
        noise_w: Option<f32>,
        cancelled: &(dyn Fn() -> bool + Sync),
    ) -> PiperResult<(Vec<f32>, u32, Vec<(usize, f64)>)> {
        if cancelled() {
            return Err(PiperError::InferenceError(
                "Piper synthesis cancelled".into(),
            ));
        }
        let phonemes = if is_phonemes {
            text.to_string()
        } else {
            text_to_phonemes(text, &self.config.espeak.voice, None)
                .map_err(|e| PiperError::PhonemizationError(format!("{}", e)))?
                .join(" ")
        };
        if cancelled() {
            return Err(PiperError::InferenceError(
                "Piper synthesis cancelled".into(),
            ));
        }

        let inf = &self.config.inference;
        let (noise_scale, length_scale, noise_w, speaker) = (
            noise_scale.unwrap_or(inf.noise_scale),
            length_scale.unwrap_or(inf.length_scale),
            noise_w.unwrap_or(inf.noise_w),
            speaker_id.unwrap_or(0),
        );
        let rate = self.config.audio.sample_rate;
        let tokens = model::phoneme_tokens(&self.config, &phonemes);
        // Each chunk is its own inference; durations of all chunks and of the inserted silence
        // form one layout so sentence marks move by the silence before them.
        let mut audio: Vec<f32> = Vec::new();
        let mut durations: Vec<f32> = Vec::new();
        let mut symbols: Vec<char> = Vec::new();
        let mut positions: Vec<usize> = Vec::new();
        let mut aligned = true;
        for (index, chunk) in pauses::plan(&tokens, self.pauses).into_iter().enumerate() {
            if cancelled() {
                return Err(PiperError::InferenceError(
                    "Piper synthesis cancelled".into(),
                ));
            }
            // Pause-only tokens (the ellipsis) end a piece but are never spoken.
            let piece: Vec<(char, i64)> = tokens[chunk.tokens]
                .iter()
                .copied()
                .filter(|(_, id)| *id != model::PAUSE_ONLY)
                .collect();
            let ids = model::ids_for_tokens(&self.config, &piece);
            let ids_len = ids.len();
            let (dropped, lead) = model::lead_shape(&self.config, &piece);
            let (mut samples, frames) = infer(
                &mut self.session,
                &self.config,
                ids,
                noise_scale,
                length_scale,
                noise_w,
                speaker,
                cancelled,
            )?;
            // The padding the voice puts around each piece would stack on the inserted pause.
            let (trim_lead, trim_tail) = (index > 0, chunk.silence_ms > 0);
            let mut frame_hop = None;
            match frames {
                Some(mut frames) if frames.len() == ids_len => {
                    let total: usize = frames.iter().map(|frames| *frames as usize).sum();
                    if total > 0 && samples.len() % total == 0 {
                        let hop = samples.len() / total;
                        frame_hop = Some(hop);
                        edges::trim_edges(&mut samples, &mut frames, hop, trim_lead, trim_tail);
                    }
                    // A dropped leading space shares the id of the lead space after BOS.
                    let lead_ids = if lead { 2 } else { 0 };
                    positions.extend((0..piece.len()).map(|at| {
                        durations.len() + 1 + lead_ids + 2 * at.saturating_sub(dropped)
                            - if at < dropped { lead_ids } else { 0 }
                    }));
                    symbols.extend(piece.iter().map(|(symbol, _)| *symbol));
                    durations.extend(frames);
                }
                _ => {
                    aligned = false;
                    edges::trim_edges(&mut samples, &mut [], 256, trim_lead, trim_tail);
                }
            }
            audio.extend(samples);
            if chunk.silence_ms > 0 {
                let wanted = (rate as usize * chunk.silence_ms as usize).div_ceil(1_000);
                // Whole model frames keep samples a multiple of the frame count.
                let hop = frame_hop.unwrap_or(1);
                let frames = wanted.div_ceil(hop);
                audio.resize(audio.len() + frames * hop, 0.0);
                durations.push(frames as f32);
            }
        }
        let marks = if aligned && !is_phonemes {
            marks::marks_at(text, &symbols, &positions, &durations, audio.len(), rate)
        } else {
            Vec::new()
        };
        Ok((audio, rate, marks))
    }

    /// Returns the speaker name→id map, or `None` for single-speaker models.
    pub fn voices(&self) -> Option<&HashMap<String, i64>> {
        if self.config.speaker_id_map.is_empty() {
            None
        } else {
            Some(&self.config.speaker_id_map)
        }
    }
}
