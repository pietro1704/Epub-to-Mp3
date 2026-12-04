//! Shared, platform-independent voice selection and isolated-segment policy.
use serde::{Deserialize, Serialize};
mod automatic_piper;
mod legacy_selection;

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
    Off,
    #[default]
    Light,
    Medium,
    Strong,
}
impl SilenceTrim {
    fn is_default(&self) -> bool {
        *self == Self::Light
    }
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
    pub fn effective_selection(
        &self,
        override_selection: Option<TtsSelection>,
        use_secondary: bool,
    ) -> Self {
        Self {
            footnote_narration: Default::default(),
            silence_trim: Default::default(),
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
    /// Serialized policy plus caller-supplied content identities; hash at the I/O seam.
    pub fn cache_fingerprint(&self, language: Option<&str>, model_content: &[String]) -> String {
        serde_json::to_string(&(self, language, model_content)).expect("TTS policy serialization")
    }
}

#[derive(Debug, Clone, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(try_from = "SegmentPolicyState")]
pub struct SegmentPolicy {
    consecutive_failures: usize,
    #[serde(default, skip_serializing_if = "is_zero")]
    recovery_remaining: usize,
    #[serde(default, skip_serializing_if = "is_zero_u64")]
    primary_retry_at_ms: u64,
    #[serde(default, skip_serializing_if = "is_zero_u64")]
    secondary_retry_at_ms: u64,
}
fn is_zero_u64(value: &u64) -> bool {
    *value == 0
}
#[cfg(not(target_arch = "wasm32"))]
fn now_ms() -> u64 {
    std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis()
        .min(u128::from(u64::MAX)) as u64
}
fn is_zero(value: &usize) -> bool {
    *value == 0
}
#[cfg(target_arch = "wasm32")]
fn now_ms() -> u64 {
    js_sys::Date::now().max(0.0).min(u64::MAX as f64) as u64
}

#[derive(Deserialize)]
#[serde(deny_unknown_fields)]
struct SegmentPolicyState {
    consecutive_failures: usize,
    #[serde(default)]
    recovery_remaining: usize,
    #[serde(default)]
    primary_retry_at_ms: u64,
    #[serde(default)]
    secondary_retry_at_ms: u64,
}
impl TryFrom<SegmentPolicyState> for SegmentPolicy {
    type Error = String;
    fn try_from(state: SegmentPolicyState) -> Result<Self, Self::Error> {
        if state.consecutive_failures > 2 || state.recovery_remaining > 8 {
            return Err("TTS policy state must contain zero to two consecutive failures".into());
        }
        Ok(Self {
            consecutive_failures: state.consecutive_failures,
            recovery_remaining: state.recovery_remaining,
            primary_retry_at_ms: state.primary_retry_at_ms,
            secondary_retry_at_ms: state.secondary_retry_at_ms,
        })
    }
}
impl SegmentPolicy {
    pub fn is_initial(&self) -> bool {
        self.consecutive_failures == 0
            && self.recovery_remaining == 0
            && self.primary_retry_at_ms == 0
            && self.secondary_retry_at_ms == 0
    }

    pub fn primary_succeeded(&mut self) {
        self.consecutive_failures = 0;
        self.recovery_remaining = 0;
        self.primary_retry_at_ms = 0;
    }
    pub fn secondary_succeeded(&mut self) {
        self.secondary_retry_at_ms = 0;
    }
    pub fn should_try_secondary(&self) -> bool {
        self.secondary_retry_at_ms <= now_ms()
    }
    pub fn defer_primary_for(&mut self, delay: std::time::Duration) {
        self.primary_retry_at_ms =
            now_ms().saturating_add(delay.as_millis().min(u128::from(u64::MAX)) as u64);
    }
    pub fn defer_secondary_for(&mut self, delay: std::time::Duration) {
        self.secondary_retry_at_ms =
            now_ms().saturating_add(delay.as_millis().min(u128::from(u64::MAX)) as u64);
    }
    /// Recovery counters are persisted with the job; cancellation never consumes a retry.
    pub fn should_try_primary(&mut self, preferences: &TtsPreferences) -> bool {
        if preferences.continues_native() && self.primary_retry_at_ms > now_ms() {
            return false;
        }
        if preferences.continues_native() && self.recovery_remaining > 0 {
            // Older jobs persisted an eight-segment cooldown. A single
            // fallback segment now bounds recovery latency without probing
            // concurrently or synthesizing throwaway health-check audio.
            self.recovery_remaining = 0;
            false
        } else {
            true
        }
    }
    pub fn provider_failed(
        &mut self,
        cancelled: bool,
        preferences: &TtsPreferences,
    ) -> Result<(), String> {
        if cancelled {
            return Err("Conversion cancelled".into());
        }
        if preferences.continues_native() {
            self.consecutive_failures = (self.consecutive_failures + 1).min(2);
            if self.consecutive_failures >= 2 {
                self.recovery_remaining = 1;
            }
            Ok(())
        } else {
            self.primary_failed(false, preferences.secondary.is_some())
        }
    }
    pub fn primary_failed(&mut self, cancelled: bool, has_secondary: bool) -> Result<(), String> {
        if cancelled {
            return Err("Conversion cancelled".into());
        }
        self.consecutive_failures += 1;
        if self.consecutive_failures >= 3 {
            return Err(
                "Primary voice failed for three consecutive segments; retry conversion".into(),
            );
        }
        if !has_secondary {
            return Err("Primary voice failed and no secondary voice is enabled".into());
        }
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn edge() -> TtsSelection {
        TtsSelection {
            engine: "edge".into(),
            session: None,
            model_id: None,
            voice: None,
        }
    }

    #[test]
    fn an_edge_primary_without_consent_migrates_to_the_default_piper_and_preserves_the_rest() {
        let secondary = TtsSelection {
            engine: "system".into(),
            session: None,
            model_id: None,
            voice: None,
        };
        let mut saved = TtsPreferences {
            footnote_narration: Default::default(),
            silence_trim: Default::default(),
            policy_version: Some(2),
            primary: edge(),
            secondary: Some(secondary.clone()),
            allow_online_fallback: false,
        };
        assert!(
            saved.validate(None).is_err(),
            "unconsented Edge primary is refused"
        );
        assert!(saved.migrate_unconsented_edge_primary());
        assert_eq!(saved.primary, TtsSelection::default());
        assert_eq!(saved.primary.model_id.as_deref(), Some(FABER_MODEL_ID));
        assert_eq!(
            saved.secondary,
            Some(secondary),
            "the reserve voice is kept"
        );
        assert_eq!(saved.policy_version, Some(2));
        assert!(!saved.allow_online_fallback);
        assert!(saved.validate(None).is_ok());
        assert!(!saved.migrate_unconsented_edge_primary(), "idempotent");
    }

    #[test]
    fn an_edge_primary_with_consent_and_every_other_primary_stay_untouched() {
        let mut consented = TtsPreferences {
            primary: edge(),
            allow_online_fallback: true,
            ..TtsPreferences::default()
        };
        let before = consented.clone();
        assert!(!consented.migrate_unconsented_edge_primary());
        assert_eq!(consented, before);
        let mut piper = TtsPreferences::default();
        assert!(!piper.migrate_unconsented_edge_primary());
        assert_eq!(piper, TtsPreferences::default());
    }

    #[test]
    fn a_reserve_that_would_repeat_the_migrated_primary_is_dropped() {
        let mut saved = TtsPreferences {
            primary: edge(),
            secondary: Some(TtsSelection::default()),
            allow_online_fallback: false,
            ..TtsPreferences::default()
        };
        assert!(saved.migrate_unconsented_edge_primary());
        assert!(saved.secondary.is_none());
    }

    #[test]
    fn rate_limit_health_checks_wait_and_survive_job_restart() {
        let preferences = TtsPreferences::app_default(true);
        let mut policy = SegmentPolicy::default();
        policy.defer_primary_for(std::time::Duration::from_secs(60));
        policy.defer_secondary_for(std::time::Duration::from_secs(60));
        let saved = serde_json::to_string(&policy).unwrap();
        let mut resumed: SegmentPolicy = serde_json::from_str(&saved).unwrap();
        assert!(!resumed.should_try_primary(&preferences));
        assert!(!resumed.should_try_secondary());
        assert_eq!(saved, serde_json::to_string(&resumed).unwrap());
        assert!(resumed.provider_failed(true, &preferences).is_err());
        assert_eq!(saved, serde_json::to_string(&resumed).unwrap());
        resumed.primary_succeeded();
        resumed.secondary_succeeded();
        assert!(resumed.should_try_primary(&preferences));
        assert!(resumed.should_try_secondary());
        assert!(resumed.is_initial());
    }
    #[test]
    fn app_policy_is_opt_in_and_legacy_snapshot_is_unchanged() {
        let app = TtsPreferences::app_default(true);
        assert!(app.continues_native());
        assert_eq!(app.primary.model_id.as_deref(), Some(FABER_MODEL_ID));
        assert!(!app.allow_online_fallback);
        assert!(TtsPreferences::app_default(false).secondary.is_none());
        let legacy: TtsPreferences = serde_json::from_str(r#"{"primary":{"engine":"piper","model_id":"pt_BR-faber-medium"},"secondary":{"engine":"system"}}"#).unwrap();
        assert!(!legacy.continues_native());
        assert!(serde_json::to_value(&legacy)
            .unwrap()
            .get("policy_version")
            .is_none());
        assert!(app.effective_selection(None, false).secondary.is_none());
        assert!(app.primary.validate(Some("en-US")).is_err());
    }
    #[test]
    fn incompatible_book_language_can_use_only_versioned_native_continuation() {
        let preferences = TtsPreferences::app_default(true);
        assert!(preferences.validate(Some("en")).is_ok());
        assert!(preferences.primary.validate(Some("en")).is_err());
        let mut legacy = preferences.clone();
        legacy.policy_version = None;
        assert!(legacy.validate(Some("en")).is_err());
        assert!(preferences
            .effective_selection(None, false)
            .validate(Some("en"))
            .is_err());
        assert!(TtsPreferences::app_default(false)
            .validate(Some("en"))
            .is_err());
        let mut malformed = preferences;
        malformed.primary.model_id = Some("../invalid-model".into());
        assert!(malformed.validate(Some("en")).is_err());
    }
    #[test]
    fn native_continuation_is_bounded_resumable_and_cancellation_safe() {
        let preferences = TtsPreferences::app_default(true);
        let mut policy = SegmentPolicy::default();
        assert!(policy.should_try_primary(&preferences));
        policy.provider_failed(false, &preferences).unwrap();
        assert!(policy.should_try_primary(&preferences));
        policy.provider_failed(false, &preferences).unwrap();
        let snapshot = serde_json::to_string(&policy).unwrap();
        assert!(policy.provider_failed(true, &preferences).is_err());
        assert_eq!(snapshot, serde_json::to_string(&policy).unwrap());
        let mut resumed: SegmentPolicy = serde_json::from_str(&snapshot).unwrap();
        assert!(!resumed.should_try_primary(&preferences));
        assert!(resumed.should_try_primary(&preferences));
        resumed.provider_failed(false, &preferences).unwrap();
        resumed.primary_succeeded();
        assert!(resumed.is_initial());
        assert!(resumed.should_try_primary(&preferences));
        let mut unsupported = preferences;
        unsupported.policy_version = Some(9);
        assert!(unsupported.validate(Some("pt-BR")).is_err());
    }
    #[test]
    fn local_voice_identifiers_are_rejected_instead_of_silently_ignored() {
        let mut faber = TtsSelection::default();
        faber.voice = Some("unimplemented-speaker".into());
        assert!(faber.validate(Some("pt-BR")).is_err());
        let system = TtsSelection {
            session: None,
            engine: "system".into(),
            model_id: None,
            voice: Some("unimplemented-voice".into()),
        };
        assert!(system.validate(None).is_err());
        let edge = TtsSelection {
            session: None,
            engine: "edge".into(),
            model_id: None,
            voice: Some("pt-BR-FranciscaNeural".into()),
        };
        assert!(edge.validate(Some("pt-BR")).is_ok());
    }

    #[test]
    fn online_secondary_requires_consent() {
        let mut p = TtsPreferences::default();
        p.secondary = Some(TtsSelection {
            session: None,
            engine: "edge".into(),
            model_id: None,
            voice: None,
        });
        assert!(p.validate(Some("pt-BR")).is_err());
        p.allow_online_fallback = true;
        assert!(p.validate(Some("pt-BR")).is_ok());
        assert!(p.validate(Some("en-US")).is_err());
    }
    fn edge_selection() -> TtsSelection {
        TtsSelection {
            session: None,
            engine: "edge".into(),
            model_id: None,
            voice: None,
        }
    }

    #[test]
    fn edge_primary_without_consent_is_refused_with_an_actionable_marker() {
        let mut p = TtsPreferences::default();
        p.primary = edge_selection();
        let error = p.validate(Some("en-US")).unwrap_err();
        assert!(error.contains("[[edge_consent_required_v1]]"), "{error}");
        assert!(error.contains("\"role\":\"primary\""), "{error}");
        // The refusal is the same whatever the language or the policy version.
        p.policy_version = Some(2);
        assert!(p
            .validate(None)
            .unwrap_err()
            .contains("[[edge_consent_required_v1]]"));
    }

    #[test]
    fn edge_primary_with_consent_is_accepted() {
        let mut p = TtsPreferences::default();
        p.primary = edge_selection();
        p.allow_online_fallback = true;
        assert!(p.validate(Some("en-US")).is_ok());
    }

    #[test]
    fn local_primaries_do_not_need_online_consent() {
        let mut p = TtsPreferences::default();
        assert!(!p.allow_online_fallback);
        assert!(p.validate(Some("pt-BR")).is_ok());
        p.primary = TtsSelection {
            session: None,
            engine: "system".into(),
            model_id: None,
            voice: None,
        };
        assert!(p.validate(Some("pt-BR")).is_ok());
    }

    #[test]
    fn secondary_refusal_uses_the_same_marker_with_its_role() {
        let mut p = TtsPreferences::default();
        p.secondary = Some(edge_selection());
        let error = p.validate(Some("pt-BR")).unwrap_err();
        assert!(error.contains("[[edge_consent_required_v1]]"), "{error}");
        assert!(error.contains("\"role\":\"secondary\""), "{error}");
    }

    #[test]
    fn legacy_job_naming_edge_is_an_explicit_online_choice() {
        let captured =
            TtsPreferences::capture_legacy_selection(Some("edge"), None, None, false).unwrap();
        assert_eq!(captured.primary.engine, "edge");
        assert!(captured.allow_online_fallback);
        assert!(captured.validate(None).is_ok());
        let piper =
            TtsPreferences::capture_legacy_selection(Some("piper"), None, None, false).unwrap();
        assert!(!piper.allow_online_fallback);
    }

    #[test]
    fn failures_stop_and_success_resets() {
        let mut p = SegmentPolicy::default();
        assert!(p.primary_failed(false, true).is_ok());
        p.primary_succeeded();
        assert!(p.primary_failed(false, true).is_ok());
        assert!(p.primary_failed(false, true).is_ok());
        assert!(p.primary_failed(false, true).is_err());
        assert!(SegmentPolicy::default().primary_failed(true, true).is_err());
    }
    #[test]
    fn manual_override_is_immutable_and_cache_is_content_sensitive() {
        let p = TtsPreferences::default();
        let edge = TtsSelection {
            session: None,
            engine: "edge".into(),
            model_id: None,
            voice: Some("pt-BR-FranciscaNeural".into()),
        };
        let effective = p.effective_selection(Some(edge), false);
        assert_eq!(p.primary.engine, "piper");
        assert_eq!(effective.primary.engine, "edge");
        assert_ne!(
            p.cache_fingerprint(Some("pt"), &["hash-a".into()]),
            p.cache_fingerprint(Some("pt"), &["hash-b".into()])
        );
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
