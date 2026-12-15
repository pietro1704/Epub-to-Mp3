//! Shared, platform-independent voice selection and isolated-segment policy.
use serde::{Deserialize, Serialize};
mod automatic_piper;
mod legacy_selection;
mod segment_policy;
#[cfg(test)]
mod tests;
mod validation;

pub use crate::punctuation_narration::PunctuationNarration;
pub use segment_policy::SegmentPolicy;

pub const FABER_MODEL_ID: &str = "pt_BR-faber-medium";
pub const AUTOMATIC_PIPER_MODEL_ID: &str = "piper-auto";

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct TtsSelection {
    pub engine: String,
    /// Versioned runtime/model/voice capture. Absent in legacy saved jobs.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub session: Option<crate::tts_session::SessionSelection>,
    #[serde(default)]
    pub model_id: Option<String>,
    #[serde(default)]
    pub voice: Option<String>,
}
impl Default for TtsSelection {
    fn default() -> Self {
        Self {
            engine: "piper".into(),
            session: None,
            model_id: Some(FABER_MODEL_ID.into()),
            voice: None,
        }
    }
}

/// Refusal for an Edge selection without online consent. The marker carries the
/// role so clients can show a localized, actionable message (turn on the online
/// consent in Settings) instead of the English reason.
pub fn edge_consent_required_message(role: &str) -> String {
    let evidence = serde_json::json!({ "engine": "edge", "role": role });
    format!(
        "Online Edge fallback requires explicit permission [[edge_consent_required_v1]]{evidence}[[/edge_consent_required_v1]]"
    )
}

/// How the narration treats footnotes (shared by every client).
/// `Inline` reads each note at its reference, between "Footnote N" markers; `Skip` leaves
/// the note bodies out of the narration entirely.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum FootnoteNarration {
    #[default]
    Inline,
    Skip,
}
impl FootnoteNarration {
    fn is_default(&self) -> bool {
        *self == Self::Inline
    }
}

/// How much silence generated speech loses before it is encoded. Since 2026-12-03 the default is
/// `Off`: generated speech keeps its own pauses unless the user picks a level. A level is part of
/// the audio cache identity, so audio made earlier with `Light` is never reused for `Off`.
/// Deliberate pauses (headings, chapter ends, notes) are appended after trimming and are
/// never affected, at any level.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "snake_case")]
pub enum SilenceTrim {
    #[default]
    Off,
    Light,
    Medium,
    Strong,
}
impl SilenceTrim {
    fn is_default(&self) -> bool {
        *self == Self::Off
    }
}

/// The answer of [`TtsPreferences::override_decision`].
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct OverrideDecision {
    pub keep_secondary: bool,
    pub carry_policy_version: bool,
    pub allow_online_fallback: bool,
}

/// `{saved, override, useSecondary?}` in, the [`OverrideDecision`] JSON out.
pub fn override_decision_json(request_json: &str) -> Result<String, serde_json::Error> {
    #[derive(Deserialize)]
    #[serde(rename_all = "camelCase")]
    struct Request {
        saved: TtsPreferences,
        r#override: TtsSelection,
        #[serde(default)]
        use_secondary: bool,
    }
    let request: Request = serde_json::from_str(request_json)?;
    serde_json::to_string(
        &request
            .saved
            .override_decision(&request.r#override, request.use_secondary),
    )
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct TtsPreferences {
    /// Missing preserves strict jobs. Version 2 permits automatic system recovery;
    /// version 3 continues only through the explicitly configured voices.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub policy_version: Option<u8>,
    pub primary: TtsSelection,
    pub secondary: Option<TtsSelection>,
    pub allow_online_fallback: bool,
    /// Additive: absent means `inline`, so saved preferences and cache identities of
    /// chapters without notes are unchanged.
    #[serde(skip_serializing_if = "FootnoteNarration::is_default")]
    pub footnote_narration: FootnoteNarration,
    /// Additive: absent means `off`; `light`, `medium` and `strong` are sent explicitly.
    #[serde(skip_serializing_if = "SilenceTrim::is_default")]
    pub silence_trim: SilenceTrim,
    #[serde(skip_serializing_if = "PunctuationNarration::is_default")]
    pub punctuation_narration: PunctuationNarration,
    /// Additive: the voice of each other language of the book (base tag -> selection), from the
    /// narration plan's `language_voices`. A passage in that language is read with it, not with
    /// the book voice. Absent keeps every earlier job and cache identity unchanged.
    #[serde(skip_serializing_if = "std::collections::BTreeMap::is_empty")]
    pub language_voices: std::collections::BTreeMap<String, TtsSelection>,
}
impl TtsPreferences {
    /// App settings opt into recovery; unversioned headless/job selections stay strict.
    pub fn app_default(system_audio_available: bool) -> Self {
        Self {
            policy_version: system_audio_available.then_some(2),
            secondary: system_audio_available.then(|| TtsSelection {
                session: None,
                engine: "system".into(),
                model_id: None,
                voice: None,
            }),
            ..Self::default()
        }
    }
    /// Saved preferences that name Edge as the primary voice WITHOUT the online consent move to the default
    /// Piper voice (the owner's decision after Edge primaries were found saved without consent). The models
    /// on disk, the secondary voice (unless it would now repeat the primary), the consent and every other
    /// field are preserved. With the consent nothing changes. Returns whether it migrated.
    pub fn migrate_unconsented_edge_primary(&mut self) -> bool {
        if self.primary.engine != "edge" || self.allow_online_fallback {
            return false;
        }
        self.primary = TtsSelection::default();
        if let Some(secondary) = &self.secondary {
            if secondary.engine == self.primary.engine
                && secondary.model_id == self.primary.model_id
                && secondary.voice == self.primary.voice
            {
                self.secondary = None;
            }
        }
        true
    }

    pub fn continues_native(&self) -> bool {
        matches!(self.policy_version, Some(2 | 3))
    }
    pub fn permits_automatic_system_voice(&self) -> bool {
        self.policy_version == Some(2)
    }
    pub fn effective_selection(
        &self,
        override_selection: Option<TtsSelection>,
        use_secondary: bool,
    ) -> Self {
        Self {
            footnote_narration: Default::default(),
            silence_trim: Default::default(),
            punctuation_narration: self.punctuation_narration,
            language_voices: Default::default(),
            policy_version: if use_secondary {
                self.policy_version
            } else {
                None
            },
            primary: override_selection.unwrap_or_else(|| self.primary.clone()),
            secondary: if use_secondary {
                self.secondary.clone()
            } else {
                None
            },
            allow_online_fallback: self.allow_online_fallback,
        }
    }
    /// What a per-job voice override keeps of these saved preferences (shared by every client):
    /// the saved secondary only when requested and not repeating the override, the policy version
    /// only with that secondary, and the saved online consent only where an online voice is
    /// actually used (that secondary, or an Edge override itself).
    pub fn override_decision(
        &self,
        override_selection: &TtsSelection,
        use_secondary: bool,
    ) -> OverrideDecision {
        let keep_secondary = use_secondary
            && self.secondary.as_ref().is_some_and(|secondary| {
                !(secondary.engine == override_selection.engine
                    && secondary.model_id == override_selection.model_id
                    && secondary.voice == override_selection.voice)
            });
        OverrideDecision {
            keep_secondary,
            carry_policy_version: keep_secondary && self.policy_version.is_some(),
            allow_online_fallback: (keep_secondary || override_selection.engine == "edge")
                && self.allow_online_fallback,
        }
    }
    /// Serialized policy plus caller-supplied content identities; hash at the I/O seam.
    pub fn cache_fingerprint(&self, language: Option<&str>, model_content: &[String]) -> String {
        serde_json::to_string(&(self, language, model_content)).expect("TTS policy serialization")
    }
}

#[cfg(test)]
mod footnote_narration_tests {
    use super::*;

    #[test]
    fn footnote_narration_is_additive_and_defaults_to_inline() {
        let saved: TtsPreferences =
            serde_json::from_str(r#"{"allow_online_fallback":false}"#).unwrap();
        assert_eq!(saved.footnote_narration, FootnoteNarration::Inline);
        // The default is not written, so saved preferences and cache identities keep their shape.
        assert!(!serde_json::to_string(&saved)
            .unwrap()
            .contains("footnote_narration"));
        let skip: TtsPreferences =
            serde_json::from_str(r#"{"footnote_narration":"skip"}"#).unwrap();
        assert_eq!(skip.footnote_narration, FootnoteNarration::Skip);
        assert!(serde_json::to_string(&skip)
            .unwrap()
            .contains(r#""footnote_narration":"skip""#));
    }
}

#[cfg(test)]
mod silence_trim_default_tests {
    use super::*;

    /// UX-REMOVE-SILENCE-DEFAULT-OFF: nothing is trimmed unless the user picks a level.
    #[test]
    fn silence_trim_defaults_to_off_and_other_levels_are_sent_explicitly() {
        assert_eq!(SilenceTrim::default(), SilenceTrim::Off);
        let saved: TtsPreferences =
            serde_json::from_str(r#"{"allow_online_fallback":false}"#).unwrap();
        assert_eq!(saved.silence_trim, SilenceTrim::Off);
        assert!(!serde_json::to_string(&saved)
            .unwrap()
            .contains("silence_trim"));
        for level in ["light", "medium", "strong"] {
            let chosen: TtsPreferences =
                serde_json::from_str(&format!(r#"{{"silence_trim":"{level}"}}"#)).unwrap();
            assert_ne!(chosen.silence_trim, SilenceTrim::Off);
            assert!(serde_json::to_string(&chosen)
                .unwrap()
                .contains(&format!(r#""silence_trim":"{level}""#)));
        }
    }
}
