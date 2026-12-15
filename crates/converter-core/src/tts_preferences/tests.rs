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
        punctuation_narration: Default::default(),
        language_voices: Default::default(),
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
    let piper = TtsPreferences::capture_legacy_selection(Some("piper"), None, None, false).unwrap();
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

mod override_decision_tests {
    use super::*;

    fn pick(engine: &str, model: Option<&str>) -> TtsSelection {
        TtsSelection {
            engine: engine.into(),
            session: None,
            model_id: model.map(Into::into),
            voice: None,
        }
    }

    fn saved(online: bool, version: Option<u8>) -> TtsPreferences {
        TtsPreferences {
            policy_version: version,
            primary: pick("piper", Some(FABER_MODEL_ID)),
            secondary: Some(pick("system", None)),
            allow_online_fallback: online,
            ..TtsPreferences::default()
        }
    }

    #[test]
    fn the_secondary_follows_only_when_requested() {
        let faber = pick("piper", Some(FABER_MODEL_ID));
        let strict = saved(false, Some(2)).override_decision(&faber, false);
        assert!(!strict.keep_secondary && !strict.carry_policy_version);
        let kept = saved(false, Some(2)).override_decision(&faber, true);
        assert!(kept.keep_secondary && kept.carry_policy_version);
        assert!(
            !saved(false, None)
                .override_decision(&faber, true)
                .carry_policy_version
        );
    }

    #[test]
    fn a_secondary_repeating_the_override_is_dropped() {
        let system = pick("system", None);
        assert!(
            !saved(true, Some(2))
                .override_decision(&system, true)
                .keep_secondary
        );
    }

    #[test]
    fn the_online_consent_follows_only_where_an_online_voice_is_used() {
        let faber = pick("piper", Some(FABER_MODEL_ID));
        let edge = pick("edge", None);
        assert!(
            !saved(true, None)
                .override_decision(&faber, false)
                .allow_online_fallback
        );
        assert!(
            saved(true, None)
                .override_decision(&edge, false)
                .allow_online_fallback
        );
        assert!(
            !saved(false, None)
                .override_decision(&edge, true)
                .allow_online_fallback
        );
        assert!(
            saved(true, None)
                .override_decision(&faber, true)
                .allow_online_fallback
        );
    }

    #[test]
    fn json_round_trip() {
        let json = r#"{"saved":{"primary":{"engine":"piper"},"allow_online_fallback":true},"override":{"engine":"edge"}}"#;
        let answer = override_decision_json(json).unwrap();
        assert!(answer.contains(r#""allowOnlineFallback":true"#), "{answer}");
    }
}
