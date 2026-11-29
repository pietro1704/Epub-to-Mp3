//! Apple apps ship eSpeak NG dictionaries for a fixed set of languages only, so
//! Piper voices of any other language must not be offered there.

use converter_core::model_catalog::{candidates, catalog_languages, ModelPlatform};
use converter_core::speech_model_library::{CatalogQuery, SpeechModelLibrary};

const SHIPPED: [&str; 9] = ["pt", "en", "es", "it", "fr", "de", "la", "el", "grc"];

fn russian_voice(platform: ModelPlatform) -> serde_json::Value {
    let snapshot = SpeechModelLibrary
        .manual_snapshot(CatalogQuery {
            language: "ru-RU".into(),
            platform,
            android_api: None,
            architecture: "arm64".into(),
            os_version: None,
        })
        .expect("snapshot");
    let value = serde_json::to_value(snapshot).expect("json");
    value["entries"]
        .as_array()
        .expect("entries")
        .iter()
        .find(|entry| entry["identity"]["model_id"] == "ru_RU-denis-medium")
        .expect("Russian voice entry")["compatibility"]
        .clone()
}

#[test]
fn apple_platforms_refuse_piper_voices_without_phoneme_data() {
    for platform in [ModelPlatform::Ios, ModelPlatform::Macos] {
        let compatibility = russian_voice(platform);
        assert_eq!(compatibility["compatible"], false);
        assert_eq!(
            compatibility["reasons"],
            serde_json::json!(["missing_phoneme_data"])
        );
        assert!(candidates("ru", platform, None)
            .iter()
            .all(|model| model.engine != "piper"));
        assert!(candidates("pt-BR", platform, None)
            .iter()
            .any(|model| model.id == "pt_BR-faber-medium"));
        for language in catalog_languages(platform, None) {
            let local_piper = candidates(&language.tag, platform, None)
                .iter()
                .any(|model| model.engine == "piper");
            assert!(!local_piper || SHIPPED.contains(&language.tag.as_str()));
        }
    }
}

#[test]
fn other_platforms_keep_every_piper_voice() {
    assert_eq!(russian_voice(ModelPlatform::Linux)["compatible"], true);
}

#[test]
fn apple_platforms_keep_listing_a_language_whose_piper_voices_are_hidden() {
    for platform in [ModelPlatform::Ios, ModelPlatform::Macos] {
        let languages = catalog_languages(platform, None);
        let russian = languages
            .iter()
            .find(|language| language.tag == "ru")
            .expect("Russian stays listed for its system voice");
        assert_eq!(russian.model_count, 0);
    }
}

#[test]
fn the_web_catalog_marks_piper_voices_outside_the_kept_languages_as_hidden() {
    for json in [
        converter_core::tts_session::catalog_json(),
        converter_core::tts_session::manual_catalog_json(),
    ] {
        let catalog: serde_json::Value = serde_json::from_str(&json).expect("catalog");
        let hidden = |id: &str| {
            let models = catalog["models"].as_array().expect("models");
            let model = models.iter().find(|model| model["id"] == id).expect(id);
            model["hidden"].clone()
        };
        assert_eq!(hidden("ru_RU-denis-medium"), true);
        assert_eq!(hidden("pt_BR-faber-medium"), false);
    }
}
