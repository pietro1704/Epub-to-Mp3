//! Licensing item L1: the catalog offers only Piper voices whose whole training chain
//! is commercially usable (Piper `docs/COMMERCIAL_USE.md`, MODEL_CARDs at the pinned
//! revision), and the pt_BR Faber/Cadu/Jeff entries point at the retrained artifacts.
use converter_core::model_catalog::{
    attribution, candidates, manual_models, model_by_id, ModelPlatform, MODELS,
};
use converter_core::model_store::ModelStore;
use converter_core::speech_model_library::{CatalogQuery, SpeechModelLibrary};

const RETRAINED_REV: &str = "670c4b326e8dfbdbbe6c14a9c5f56d4bb93dcd05";
const LESSAC_LINEAGE_REV: &str = "c10ece1aade47bb51c153c893d14e5bf8e5b7117";

/// Voices removed from the catalog: their training chain includes a lessac/ryan base,
/// a non-commercial dataset, or a licence/lineage that the model card does not document.
const REMOVED_VOICES: &[&str] = &[
    "ar_JO-kareem-medium",
    "cy_GB-gwryw_gogleddol-medium",
    "da_DK-talesyntese-medium",
    "de_DE-thorsten-high",
    "el_GR-joy-medium",
    "fa_IR-amir-medium",
    "hi_IN-pratham-medium",
    "hy_AM-gor-medium",
    "id_ID-news_tts-medium",
    "is_IS-bui-medium",
    "ka_GE-natia-medium",
    "ku_TR-berfin_renas-medium",
    "lb_LU-marylux-medium",
    "lv_LV-aivars-medium",
    "ml_IN-arjun-medium",
    "pl_PL-bass-high",
    "sl_SI-artur-medium",
    "sq_AL-edon-medium",
    "sr_RS-serbski_institut-medium",
    "sv_SE-alma-medium",
    "sw_CD-lanfrica-medium",
    "te_IN-maya-medium",
    "tr_TR-dfki-medium",
    "uk_UA-mykyta-high",
    "ur_PK-fasih-medium",
    "zh_CN-huayan-medium",
];

/// Explicit, manual-only low-quality voices that stay installable on request. They are
/// never defaults or fallbacks (see `public_catalogs_exclude_piper_low_voices`).
const EXPLICIT_RESEARCH_VOICES: &[&str] = &["pt_BR-edresson-low", "en_US-lessac-low"];

/// (id, model sha256, model bytes, config sha256, config bytes)
const RELICENSED: &[(&str, &str, u64, &str, u64)] = &[
    (
        "pt_BR-faber-medium",
        "75e913eb463db0b6ac7ddf68d3e4c9ac19ace36dc3b710a81039b448352b8ffc",
        63_221_984,
        "6b6801319e5a70aa4d75c63343515f55d1cd671ecd1ac511586bc16216812261",
        6_257,
    ),
    (
        "pt_BR-cadu-medium",
        "d5a662e3f606d5a49dd29ba9ce90c304ae45dd9543f8b0c773bcb0de282499de",
        63_221_984,
        "28c27ae86debf5e304176c5be533bbb3a483e456f42272eeb7dbfede48dae741",
        6_256,
    ),
    (
        "pt_BR-jeff-medium",
        "82ddcdb01a0342f078bd89ce2815eda27185818d15e15f06fb9a72ac3bce94e1",
        63_221_984,
        "8dc6e33760a02bc217ae83f8a8ede973c08b0e46c240f48f7f9fb9f0dbe45e0b",
        6_256,
    ),
];

#[test]
fn faber_cadu_and_jeff_point_to_the_relicensed_artifacts() {
    for &(id, model_sha, model_bytes, config_sha, config_bytes) in RELICENSED {
        let model = model_by_id(id).unwrap_or_else(|| panic!("missing {id}"));
        let [weights, config] = model.artifacts else {
            panic!("{id} must have exactly model and config artifacts");
        };
        assert_eq!(
            (weights.sha256, weights.bytes),
            (model_sha, model_bytes),
            "{id}"
        );
        assert_eq!(
            (config.sha256, config.bytes),
            (config_sha, config_bytes),
            "{id}"
        );
        for artifact in model.artifacts {
            assert!(
                artifact.url.contains(&format!("/resolve/{RETRAINED_REV}/")),
                "{id} {} must be pinned to the retrained revision: {}",
                artifact.name,
                artifact.url
            );
        }
        assert_eq!(model.download_bytes, model_bytes + config_bytes, "{id}");
        let evidence = model.metadata.licence.evidence_url.expect("model card");
        assert!(evidence.contains(RETRAINED_REV), "{id}: {evidence}");
    }
}

#[test]
fn no_default_catalog_voice_comes_from_the_lessac_lineage_revision() {
    // Voices that did not change in the retrain (trained from scratch on public-domain
    // data) keep their immutable old pin; every other voice must use the retrained rev.
    const UNCHANGED: &[&str] = &[
        "en_US-ljspeech-medium",
        "en_US-ljspeech-high",
        "en_US-kristin-medium",
    ];
    for model in MODELS.iter().filter(|model| !model.artifacts.is_empty()) {
        if UNCHANGED.contains(&model.id) {
            continue;
        }
        for artifact in model.artifacts {
            assert!(
                !artifact.url.contains(LESSAC_LINEAGE_REV),
                "{} still downloads a pre-retrain artifact: {}",
                model.id,
                artifact.url
            );
        }
    }
}

#[test]
fn research_only_and_undocumented_lineage_voices_are_not_in_the_catalog() {
    for id in REMOVED_VOICES {
        assert!(model_by_id(id).is_none(), "{id} must not be offered");
    }
}

#[test]
fn research_lineage_voices_stay_manual_only_and_never_become_defaults() {
    for id in EXPLICIT_RESEARCH_VOICES {
        assert!(
            MODELS.iter().all(|model| model.id != *id),
            "{id} must not be in the enumerated catalog"
        );
        assert!(manual_models().any(|model| model.id == *id), "{id}");
    }
    for language in ["pt", "en", "es", "de", "fr", "it"] {
        for platform in [
            ModelPlatform::Macos,
            ModelPlatform::Ios,
            ModelPlatform::Linux,
        ] {
            for model in candidates(language, platform, None) {
                assert!(
                    !EXPLICIT_RESEARCH_VOICES.contains(&model.id),
                    "{} is a default candidate for {language}",
                    model.id
                );
            }
        }
    }
    assert_eq!(
        candidates("pt", ModelPlatform::Macos, None)[0].id,
        "pt_BR-faber-medium"
    );
}

#[test]
fn no_enumerated_voice_carries_a_non_commercial_licence() {
    for model in MODELS.iter() {
        let Some(id) = model.metadata.licence.id else {
            continue;
        };
        let upper = id.to_ascii_uppercase();
        assert!(
            !upper.contains("-NC") && !upper.contains("RESEARCH"),
            "{} has licence {id}",
            model.id
        );
    }
}

#[test]
fn hifi_tts_derived_voices_carry_the_cc_by_credit() {
    for id in [
        "pt_BR-faber-medium",
        "ca_ES-upc_ona-medium",
        "cs_CZ-jirka-medium",
        "en_GB-cori-medium",
        "fr_FR-siwis-medium",
        "hu_HU-anna-medium",
        "pt_PT-tugão-medium",
        "it_IT-paola-medium",
        "nl_BE-nathalie-medium",
        "sk_SK-lili-medium",
        "vi_VN-vais1000-medium",
    ] {
        let credit = attribution(id).unwrap_or_else(|| panic!("{id} needs a Hi-Fi TTS credit"));
        for needle in ["Hi-Fi", "CC BY 4.0", "openslr.org/109"] {
            assert!(
                credit.contains(needle),
                "{id}: {needle} missing from {credit}"
            );
        }
    }
    let antton = attribution("eu_ES-antton-medium").expect("synthetic CC BY dataset credit");
    assert!(antton.contains("Itzune") && antton.contains("HiTZ"));
}

#[test]
fn installed_files_of_a_removed_catalog_voice_are_preserved() {
    // Removing a voice from the catalog must never delete a user's installed copy:
    // the library lists only catalog entries and never sweeps the models root.
    let root = tempfile::tempdir().unwrap();
    let kept = root.path().join("tr_TR-dfki-medium");
    std::fs::create_dir_all(&kept).unwrap();
    std::fs::write(kept.join("model.onnx"), b"user installed weights").unwrap();
    std::fs::write(kept.join("model.onnx.json"), b"{}").unwrap();
    let store = ModelStore::new(root.path());
    for language in ["tr-TR", "pt-BR"] {
        let snapshot = SpeechModelLibrary
            .snapshot_with_inspection(
                CatalogQuery {
                    language: language.into(),
                    platform: ModelPlatform::Macos,
                    android_api: None,
                    architecture: "x86_64".into(),
                    os_version: Some("12.0".into()),
                },
                &store,
                &[],
            )
            .unwrap();
        assert!(snapshot
            .entries
            .iter()
            .all(|entry| entry.identity.model_id != "tr_TR-dfki-medium"));
    }
    assert_eq!(
        std::fs::read(kept.join("model.onnx")).unwrap(),
        b"user installed weights"
    );
    assert!(kept.join("model.onnx.json").exists());
}
