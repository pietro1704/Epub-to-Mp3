mod marks;
mod model;
mod model_config;

use std::collections::HashMap;
use std::fs::File;
use std::path::Path;

use espeak_rs::text_to_phonemes;
use ort::session::Session;
use serde_json;

use model::infer;
pub use model::ModelConfig;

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
        Session::builder().map_err(|e| {
            PiperError::FailedToLoadResource(format!("Failed to create session builder: {}", e))
        })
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
        Ok(Self { config, session })
    }

    pub fn from_session(session: Session, config: ModelConfig) -> Self {
        Self { session, config }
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
        let (samples, durations) = infer(
            &mut self.session,
            &self.config,
            &phonemes,
            noise_scale.unwrap_or(inf.noise_scale),
            length_scale.unwrap_or(inf.length_scale),
            noise_w.unwrap_or(inf.noise_w),
            speaker_id.unwrap_or(0),
            cancelled,
        )?;

        let rate = self.config.audio.sample_rate;
        let marks = match durations {
            Some(durations) if !is_phonemes => marks::sentence_marks(
                text,
                &model::phoneme_tokens(&self.config, &phonemes)
                    .into_iter()
                    .map(|(symbol, _)| symbol)
                    .collect::<Vec<_>>(),
                &durations,
                samples.len(),
                rate,
            ),
            _ => Vec::new(),
        };
        Ok((samples, rate, marks))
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
