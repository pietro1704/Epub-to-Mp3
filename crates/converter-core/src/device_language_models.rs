//! Which Piper voice each client downloads by itself (PIPER-AUTO-INSTALL-DEVICE-LANGUAGE).
//!
//! Pure: no I/O, no download. The client asks once per launch with the device languages and the
//! installed ids, then runs its existing installer with progress for each entry. The same
//! `ideal_model` is the voice preselected when a book's language has no installed model.
use crate::model_catalog::{
    attribution, automatic_piper_models, candidates, ModelPlatform, TtsModelDescriptor,
};
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
pub struct IdealModel {
    pub language: String,
    pub model_id: String,
    pub download_bytes: u64,
    /// SPDX id of the voice dataset licence, when the catalog knows it.
    pub licence_id: Option<String>,
    /// Credit line the licence requires wherever the voice is offered.
    pub attribution: Option<String>,
}

/// The catalog's ideal Piper voice for `language` on `platform`, if any. It is the job's own
/// automatic ranking (`piper-auto`), so the voice downloaded, preselected and later used agree.
pub fn ideal_model(
    language: &str,
    platform: ModelPlatform,
    android_api: Option<u32>,
) -> Option<&'static TtsModelDescriptor> {
    let supported = candidates(language, platform, android_api);
    automatic_piper_models(language)
        .into_iter()
        .find(|model| supported.iter().any(|candidate| candidate.id == model.id))
}

pub(crate) fn describe(language: &str, model: &TtsModelDescriptor) -> IdealModel {
    IdealModel {
        language: language.to_owned(),
        model_id: model.id.to_owned(),
        download_bytes: model.download_bytes,
        licence_id: model.metadata.licence.id.map(str::to_owned),
        attribution: attribution(model.id).map(str::to_owned),
    }
}

/// Licences a voice may carry to be downloaded without the listener asking: permissive terms that
/// allow commercial use. Share-alike or unknown licences stay a manual choice.
pub const AUTO_INSTALL_LICENCES: [&str; 5] = [
    "CC0-1.0",
    "CC-BY-4.0",
    "MIT",
    "Apache-2.0",
    "LicenseRef-Public-Domain",
];

fn auto_install_allowed(model: &TtsModelDescriptor) -> bool {
    model
        .metadata
        .licence
        .id
        .is_some_and(|id| AUTO_INSTALL_LICENCES.contains(&id))
        && (model.metadata.licence.id != Some("CC-BY-4.0") || attribution(model.id).is_some())
}

fn base(tag: &str) -> String {
    tag.split(['-', '_'])
        .next()
        .unwrap_or(tag)
        .to_ascii_lowercase()
}

/// Voices to download on first launch: the ideal voice of each distinct base language of the
/// device, in the device's order, skipping installed voices and languages without a catalog voice.
pub fn first_launch_plan(
    device_languages: &[String],
    installed_model_ids: &[String],
    platform: ModelPlatform,
    android_api: Option<u32>,
) -> Vec<IdealModel> {
    let mut seen = Vec::new();
    let mut plan = Vec::new();
    for tag in device_languages {
        let language = base(tag);
        if language.is_empty() || seen.contains(&language) {
            continue;
        }
        seen.push(language.clone());
        let Some(model) = ideal_model(tag, platform, android_api) else {
            continue;
        };
        if auto_install_allowed(model) && !installed_model_ids.iter().any(|id| id == model.id) {
            plan.push(describe(&language, model));
        }
    }
    plan
}

pub const SCHEMA_VERSION: u32 = 1;

#[derive(Debug, Deserialize)]
struct PlanRequest {
    schema_version: u32,
    device_languages: Vec<String>,
    #[serde(default)]
    installed_model_ids: Vec<String>,
    platform: ModelPlatform,
    #[serde(default)]
    android_api: Option<u32>,
}

/// JSON boundary shared by FFI and WASM: `{schema_version, device_languages, installed_model_ids,
/// platform, android_api?}` in, `{schema_version, models:[IdealModel]}` out.
pub fn first_launch_plan_json(request_json: &str) -> Result<String, String> {
    let request: PlanRequest = serde_json::from_str(request_json).map_err(|e| e.to_string())?;
    if request.schema_version != SCHEMA_VERSION {
        return Err(format!(
            "unsupported first launch models request schema {}",
            request.schema_version
        ));
    }
    let models = first_launch_plan(
        &request.device_languages,
        &request.installed_model_ids,
        request.platform,
        request.android_api,
    );
    serde_json::to_string(
        &serde_json::json!({ "schema_version": SCHEMA_VERSION, "models": models }),
    )
    .map_err(|e| e.to_string())
}

#[cfg(test)]
#[path = "device_language_models_tests.rs"]
mod tests;
