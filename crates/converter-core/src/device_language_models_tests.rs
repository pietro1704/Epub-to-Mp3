use super::*;
use crate::model_catalog::{attribution, model_by_id};

fn langs(tags: &[&str]) -> Vec<String> {
    tags.iter().map(|tag| (*tag).to_owned()).collect()
}

#[test]
fn a_brazilian_device_gets_faber_with_its_licence_credit() {
    let plan = first_launch_plan(&langs(&["pt-BR"]), &[], ModelPlatform::Ios, None);
    assert_eq!(plan.len(), 1);
    assert_eq!(plan[0].language, "pt");
    assert_eq!(plan[0].model_id, "pt_BR-faber-medium");
    assert!(plan[0].download_bytes > 0);
    assert_eq!(plan[0].licence_id.as_deref(), Some("CC0-1.0"));
    assert!(plan[0]
        .attribution
        .as_deref()
        .unwrap()
        .contains("CC BY 4.0"));
}

#[test]
fn device_languages_dedupe_by_base_language_and_keep_the_device_order() {
    let plan = first_launch_plan(
        &langs(&["pt-BR", "en-US", "pt-PT", "en_GB"]),
        &[],
        ModelPlatform::Macos,
        None,
    );
    let order: Vec<_> = plan.iter().map(|entry| entry.language.as_str()).collect();
    assert_eq!(order, ["pt", "en"]);
}

#[test]
fn installed_voices_and_unknown_languages_are_skipped() {
    let installed = langs(&["pt_BR-faber-medium"]);
    let plan = first_launch_plan(
        &langs(&["pt-BR", "xx"]),
        &installed,
        ModelPlatform::Linux,
        None,
    );
    assert!(plan.is_empty());
}

#[test]
fn first_launch_never_downloads_a_voice_without_a_commercial_permissive_licence() {
    let all: Vec<String> = crate::model_catalog::LANGUAGE_POPULARITY
        .iter()
        .map(|tag| (*tag).to_owned())
        .collect();
    let plan = first_launch_plan(&all, &[], ModelPlatform::Android, Some(34));
    assert!(plan.len() > 10);
    for entry in &plan {
        let licence = entry.licence_id.as_deref().expect("known licence");
        assert!(
            AUTO_INSTALL_LICENCES.contains(&licence),
            "{}",
            entry.model_id
        );
        if licence == "CC-BY-4.0" {
            assert!(
                entry.attribution.is_some(),
                "{} lacks its credit",
                entry.model_id
            );
        }
        assert!(model_by_id(&entry.model_id).is_some());
    }
    // Share-alike Catalan stays a manual choice.
    assert!(plan.iter().all(|entry| entry.language != "ca"));
}

#[test]
fn the_voice_offered_for_a_missing_model_is_the_same_ideal_voice() {
    use crate::language_model_resolution::{resolve, ResolutionRequest, SCHEMA_VERSION};
    let request = ResolutionRequest {
        schema_version: SCHEMA_VERSION,
        book_language: "en".into(),
        per_language_choices: Default::default(),
        book_voice: None,
        primary: None,
        allow_online_fallback: false,
        allow_automatic_system_voice_fallback: true,
        installed_model_ids: Vec::new(),
        system_voices: Vec::new(),
        platform: ModelPlatform::Ios,
        android_api: None,
    };
    let missing = resolve(&request).missing.unwrap();
    let ideal = ideal_model("en", ModelPlatform::Ios, None).unwrap();
    assert_eq!(missing.ideal.as_ref().unwrap().model_id, ideal.id);
    assert_eq!(missing.suggested[0].model_id, ideal.id);
}
