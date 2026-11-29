use super::*;
use crate::tts_preferences::TtsSelection;

pub fn runtime_for(provider: &str) -> Option<&'static str> {
    match provider {
        "piper" => Some(if cfg!(target_arch = "wasm32") {
            "piper-web"
        } else {
            "piper"
        }),
        "edge" => Some("edge-websocket"),
        "system" => Some(if cfg!(target_arch = "wasm32") {
            "web-speech"
        } else {
            "platform-speech"
        }),
        _ => None,
    }
}
impl SessionSelection {
    #[cfg(not(target_arch = "wasm32"))]
    pub(crate) fn explicit_low_piper_model(
        &self,
    ) -> Option<&'static crate::model_catalog::TtsModelDescriptor> {
        let id = self.model_id.as_deref()?;
        let model = crate::model_catalog::model_by_id(id)?;
        (self.provider == "piper"
            && self.runtime == "piper"
            && model.engine == self.provider
            && model.metadata.presentation.quality == crate::model_catalog::QualityTier::Low
            && self.model_revision.is_some()
            && self.model_revision == crate::model_catalog::model_revision(model))
        .then_some(model)
    }
    pub fn from_legacy(selection: &TtsSelection) -> Result<Self, TtsFailure> {
        if let Some(session) = &selection.session {
            selection
                .validate(None)
                .map_err(|message| TtsFailure::new(FailureKind::InvalidSelection, message))?;
            return Ok(session.clone());
        }
        let runtime = runtime_for(&selection.engine).ok_or_else(|| {
            TtsFailure::new(
                FailureKind::InvalidSelection,
                format!("Unsupported provider: {}", selection.engine),
            )
        })?;
        Ok(Self {
            version: CONTRACT_VERSION,
            provider: selection.engine.clone(),
            runtime: runtime.into(),
            model_id: selection.model_id.clone(),
            model_revision: None,
            voice: selection.voice.clone(),
            options: BTreeMap::new(),
        })
    }
    pub fn validate(
        &self,
        descriptor: &ProviderDescriptor,
        language: &str,
    ) -> Result<(), TtsFailure> {
        let invalid = |message: &str| TtsFailure::new(FailureKind::InvalidSelection, message);
        if self.version != CONTRACT_VERSION
            || self.provider != descriptor.provider
            || self.runtime != descriptor.runtime
        {
            return Err(invalid("Unsupported synthesis contract or runtime"));
        }
        if self
            .options
            .keys()
            .any(|key| !descriptor.capabilities.configurable_options.contains(key))
        {
            return Err(invalid("This adapter does not accept synthesis options"));
        }
        if !descriptor.capabilities.audio_bytes {
            return Err(invalid("This runtime supports listening only"));
        }
        let language_code = language
            .split(['-', '_'])
            .next()
            .unwrap_or(language)
            .to_ascii_lowercase();
        if !language.is_empty()
            && !descriptor.capabilities.languages.is_empty()
            && !descriptor.capabilities.languages.iter().any(|value| {
                value.eq_ignore_ascii_case(language) || value.eq_ignore_ascii_case(&language_code)
            })
        {
            return Err(invalid("Language is unavailable in this runtime"));
        }
        if let Some(voice) = &self.voice {
            if !descriptor.capabilities.voice_selection {
                return Err(invalid(
                    "This runtime does not accept an explicit voice selection",
                ));
            }
            if !descriptor.capabilities.voices.is_empty()
                && !descriptor.capabilities.voices.contains(voice)
            {
                return Err(invalid("Voice is unavailable in this runtime"));
            }
        }
        if let Some(id) = &self.model_id {
            let model = crate::model_catalog::model_by_id(id)
                .filter(|model| model.engine == self.provider)
                .ok_or_else(|| invalid("Unknown model/provider selection"))?;
            if model.engine == "piper"
                && crate::model_catalog::validate_piper_quality(id).is_err()
                && (!matches!(self.runtime.as_str(), "piper" | "piper-web")
                    || self.model_revision.is_none())
            {
                return Err(invalid(
                    "Piper low quality models require an explicit catalog revision",
                ));
            }
            let code = language
                .split(['-', '_'])
                .next()
                .unwrap_or(language)
                .to_ascii_lowercase();
            if !language.is_empty() && !model.languages.iter().any(|value| *value == code) {
                // Preserve a versioned machine-readable envelope through legacy string ABIs.
                // Clients localize presentation and offer a per-job selection, never a download.
                let context = serde_json::json!({ "language": language, "model_id": id });
                return Err(invalid(&format!(
                    "Model does not support this language [[tts_language_mismatch_v1]]{context}[[/tts_language_mismatch_v1]]"
                )));
            }
            if let Some(revision) = &self.model_revision {
                if crate::model_catalog::model_revision(model).as_ref() != Some(revision) {
                    return Err(invalid(
                        "Model revision does not match its catalog manifest",
                    ));
                }
            }
        } else if crate::model_catalog::MODELS
            .iter()
            .any(|model| model.engine == self.provider)
        {
            return Err(invalid("This provider requires an installed model"));
        }
        Ok(())
    }
}

pub fn builtin_descriptors() -> Vec<ProviderDescriptor> {
    let mut descriptors: Vec<_> = [
        ("piper", "piper", AudioFormat::WavPcm16, false),
        ("edge", "edge-websocket", AudioFormat::Mp3, true),
        ("system", "platform-speech", AudioFormat::WavPcm16, false),
    ]
    .into_iter()
    .map(|(provider, runtime, format, online)| ProviderDescriptor {
        provider: provider.into(),
        runtime: runtime.into(),
        // Cache identity: never the package version (see NATIVE_RUNTIME_REVISION).
        revision: NATIVE_RUNTIME_REVISION.into(),
        targets: vec![
            "ios".into(),
            "macos".into(),
            "android".into(),
            "linux".into(),
            "windows".into(),
        ],
        capabilities: TtsCapabilities {
            audio_formats: vec![format],
            languages: Vec::new(),
            voices: Vec::new(),
            voice_selection: provider == "edge",
            configurable_options: Vec::new(),
            max_text_chars: 800,
            cancellation: if provider == "edge" || provider == "system" {
                CancellationCapability::Cooperative
            } else {
                CancellationCapability::AfterCall
            },
            streaming: false,
            audio_bytes: true,
            online,
        },
    })
    .collect();
    let mut browser = descriptors[0].clone();
    browser.runtime = "piper-web".into();
    browser.revision = "piper-web/2;phonemize/1.0.0;ort/1.30.0".into();
    browser.targets = vec!["web".into()];
    browser.capabilities.audio_formats = vec![AudioFormat::Mp3];
    browser.capabilities.voice_selection = true;
    browser.capabilities.cancellation = CancellationCapability::TerminateWorker;
    descriptors.push(browser);
    let mut listening = descriptors[2].clone();
    listening.runtime = "web-speech".into();
    listening.targets = vec!["web".into()];
    listening.capabilities.audio_bytes = false;
    listening.capabilities.audio_formats.clear();
    descriptors.push(listening);
    descriptors
}

pub fn catalog_json() -> String {
    catalog_json_for(crate::model_catalog::MODELS.iter(), false)
}

/// Returns model choices for an explicitly opened installation browser.
pub fn manual_catalog_json() -> String {
    catalog_json_for(crate::model_catalog::manual_models(), true)
}

fn catalog_json_for(
    models: impl Iterator<Item = &'static crate::model_catalog::TtsModelDescriptor>,
    manual: bool,
) -> String {
    let models: Vec<_> = models
        .map(|model| {
            let mut descriptor = serde_json::to_value(model).expect("model descriptor");
            if manual {
                descriptor["manual_only"] = serde_json::json!(
                    model.metadata.presentation.quality == crate::model_catalog::QualityTier::Low
                );
            }
            // The web lists the same voices as the iPhone, which ships these phoneme data.
            descriptor["hidden"] = serde_json::json!(
                !model.has_phoneme_data(crate::model_catalog::ModelPlatform::Ios)
            );
            descriptor["runtime"] = serde_json::json!(runtime_for(model.engine));
            descriptor["revision"] =
                serde_json::json!(crate::model_catalog::model_revision(model).unwrap_or_default());
            descriptor
        })
        .collect();
    serde_json::json!({ "version": CONTRACT_VERSION, "default_selection": SessionSelection::from_legacy(&TtsSelection::default()).expect("default selection"),
        "providers": builtin_descriptors(), "models": models }).to_string()
}
