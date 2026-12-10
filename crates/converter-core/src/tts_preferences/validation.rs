//! Selection and preference validation: engines, scoped model IDs, language fit and consent.
use super::{edge_consent_required_message, TtsPreferences, TtsSelection, FABER_MODEL_ID};

impl TtsSelection {
    pub fn same_request(&self, other: &Self) -> bool {
        let runtime = |selection: &Self| {
            selection
                .session
                .as_ref()
                .map(|session| session.runtime.clone())
                .unwrap_or_else(|| {
                    crate::tts_session::runtime_for(&selection.engine)
                        .unwrap_or(&selection.engine)
                        .to_owned()
                })
        };
        self.engine == other.engine
            && self.model_id == other.model_id
            && self.voice == other.voice
            && runtime(self) == runtime(other)
            && self
                .session
                .as_ref()
                .map(|session| session.options.iter())
                .into_iter()
                .flatten()
                .eq(other
                    .session
                    .as_ref()
                    .map(|session| session.options.iter())
                    .into_iter()
                    .flatten())
    }
    pub fn validate(&self, language: Option<&str>) -> Result<(), String> {
        if self.engine == "kokoro" {
            return Err("Unsupported TTS engine: kokoro".into());
        }
        let runtime = self
            .session
            .as_ref()
            .map(|session| session.runtime.as_str());
        if self.engine == "piper" && !matches!(runtime, Some("piper" | "piper-web")) {
            crate::model_catalog::validate_piper_quality(
                self.model_id.as_deref().unwrap_or_default(),
            )?;
        }
        if let Some(session) = &self.session {
            if self.model_id.as_deref().is_some_and(|id| {
                id.is_empty()
                    || id == "."
                    || id == ".."
                    || id.contains(['/', '\\'])
                    || id.chars().any(char::is_control)
            }) {
                return Err("Invalid scoped model ID".into());
            }
            if session.version != crate::tts_session::CONTRACT_VERSION
                || session.provider != self.engine
                || session.model_id != self.model_id
                || session.voice != self.voice
                || session.runtime.is_empty()
            {
                return Err("Conflicting or unsupported versioned TTS selection".into());
            }
            if let Some(descriptor) =
                crate::tts_session::builtin_descriptors()
                    .into_iter()
                    .find(|descriptor| {
                        descriptor.provider == session.provider
                            && descriptor.runtime == session.runtime
                    })
            {
                session
                    .validate(&descriptor, language.unwrap_or(""))
                    .map_err(|error| error.to_string())?;
            }
            return Ok(());
        }
        if !matches!(self.engine.as_str(), "piper" | "edge" | "system") {
            return Err(format!("Unsupported TTS engine: {}", self.engine));
        }
        if self.engine != "edge" && self.voice.is_some() {
            return Err("Voice identifiers are supported by Edge; local voices are selected through their model".into());
        }
        if self.engine == "piper" {
            let id = self
                .model_id
                .as_deref()
                .ok_or("Piper requires a model ID")?;
            if id.is_empty() || id.contains('/') || id.contains('\\') || id == "." || id == ".." {
                return Err("Invalid Piper model ID".into());
            }
            if id == FABER_MODEL_ID
                && language.is_some_and(|lang| {
                    !lang.eq_ignore_ascii_case("pt")
                        && !lang.eq_ignore_ascii_case("pt-BR")
                        && !lang.eq_ignore_ascii_case("pt_BR")
                })
            {
                return Err(crate::language::mismatch_message(
                    language.unwrap_or_default(),
                    id,
                    "Faber medium supports Portuguese; choose a compatible voice for this book",
                ));
            }
        } else if self.model_id.is_some() {
            return Err("Only Piper selections accept a local model ID".into());
        }
        Ok(())
    }
}

impl TtsPreferences {
    pub fn validate(&self, language: Option<&str>) -> Result<(), String> {
        if self.policy_version.is_some_and(|v| !matches!(v, 2 | 3)) {
            return Err("Unsupported TTS policy version".into());
        }
        // Continuation policies may recover through a compatible configured voice.
        // Validate language eligibility at synthesis; captured strict jobs still
        // reject an incompatible primary before conversion starts.
        let primary_language = if self.continues_native() {
            None
        } else {
            language
        };
        self.primary.validate(primary_language)?;
        // Online Edge speech never runs without the user's online consent, as the
        // primary voice either; the job is refused before any synthesis.
        if self.primary.engine == "edge" && !self.allow_online_fallback {
            return Err(edge_consent_required_message("primary"));
        }
        if let Some(secondary) = &self.secondary {
            if secondary.engine == "piper" {
                crate::model_catalog::validate_piper_quality(
                    secondary.model_id.as_deref().unwrap_or_default(),
                )?;
            }
            secondary.validate(primary_language)?;
            if secondary.same_request(&self.primary) {
                return Err("Secondary voice must differ from primary".into());
            }
            if secondary.engine == "edge" && !self.allow_online_fallback {
                return Err(edge_consent_required_message("secondary"));
            }
        }
        Ok(())
    }
}
