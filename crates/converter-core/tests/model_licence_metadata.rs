use converter_core::model_catalog::{model_by_id, LicenceCategory, LicenceValidation};

fn licence(id: &str) -> converter_core::model_catalog::LicenceDescriptor {
    model_by_id(id)
        .unwrap_or_else(|| panic!("missing {id}"))
        .metadata
        .licence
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
fn every_installable_catalog_model_has_a_verified_licence() {
    // Only the "piper-default" family placeholder (no artifacts, nothing to download)
    // may lack a licence. Every model with artifacts, Piper voices included, needs a
    // licence id and evidence; unverified voices are removed from the catalog.
    let unverified: Vec<_> = converter_core::model_catalog::manual_models()
        .filter(|model| !model.artifacts.is_empty())
        .filter(|model| {
            let licence = model.metadata.licence;
            licence.id.is_none()
                || licence.evidence_url.is_none()
                || licence.validation == LicenceValidation::Unknown
                || licence.category == LicenceCategory::Unknown
        })
        .map(|model| model.id)
        .collect();
    assert!(
        unverified.is_empty(),
        "models without a verified licence: {unverified:?}"
    );
}
