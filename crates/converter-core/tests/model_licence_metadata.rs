use converter_core::model_catalog::{attribution, model_by_id, LicenceCategory, LicenceValidation};

fn licence(id: &str) -> converter_core::model_catalog::LicenceDescriptor {
    model_by_id(id)
        .unwrap_or_else(|| panic!("missing {id}"))
        .metadata
        .licence
}

#[test]
fn edresson_is_cc_by_with_attribution_and_the_non_commercial_base_disclosed() {
    let licence = licence("pt_BR-edresson-low");
    assert_eq!(licence.id, Some("CC-BY-4.0"));
    assert_eq!(licence.category, LicenceCategory::Dataset);
    assert!(licence
        .evidence_url
        .unwrap()
        .ends_with("/pt/pt_BR/edresson/low/MODEL_CARD"));
    let credit = attribution("pt_BR-edresson-low").expect("CC BY needs a credit line");
    for needle in [
        "Edresson Casanova",
        "TTS-Portuguese-Corpus",
        "CC BY 4.0",
        "CC BY-NC-SA 4.0",
    ] {
        assert!(credit.contains(needle), "{needle} missing from {credit}");
    }
}

#[test]
fn lessac_records_its_research_licence_instead_of_unknown() {
    let licence = licence("en_US-lessac-low");
    assert_eq!(licence.id, Some("LicenseRef-Blizzard-2013-Lessac-Research"));
    assert!(licence
        .evidence_url
        .unwrap()
        .ends_with("lessac_blizzard2013/license.html"));
}

#[test]
fn unavailable_engines_carry_their_verified_upstream_licences() {
    let melo = licence("melotts");
    assert_eq!(
        (melo.id, melo.category),
        (Some("MIT"), LicenceCategory::ModelWeights)
    );
    assert_eq!(melo.validation, LicenceValidation::CreatorDeclared);
    let qwen = licence("qwen3-tts-0.6b");
    assert_eq!(
        (qwen.id, qwen.category),
        (Some("Apache-2.0"), LicenceCategory::ModelWeights)
    );
    assert_eq!(qwen.validation, LicenceValidation::CreatorDeclared);
}

#[test]
fn only_the_deliberately_unresolved_default_stays_unknown() {
    // "piper-default" is a family entry without artifacts; its voices carry their own licences.
    let unknown: Vec<_> = converter_core::model_catalog::MODELS
        .iter()
        .filter(|model| model.metadata.licence.id.is_none())
        .map(|model| model.id)
        .collect();
    assert_eq!(unknown, ["piper-default"]);
}
