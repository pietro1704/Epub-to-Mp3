use super::*;
use crate::model_catalog::MODELS;

#[tokio::test]
async fn publishes_downloaded_artifact_without_deleting_it_first() {
    let root = tempfile::tempdir().unwrap();
    let temporary = root.path().join("model.onnx.part");
    let destination = root.path().join("model.onnx");
    tokio::fs::write(&temporary, b"verified model bytes")
        .await
        .unwrap();

    tokio::fs::rename(&temporary, &destination).await.unwrap();

    assert!(!temporary.exists());
    assert_eq!(
        tokio::fs::read(&destination).await.unwrap(),
        b"verified model bytes"
    );
}

#[tokio::test]
async fn rejects_unverified_install_before_network_access() {
    let store = ModelStore::new(std::env::temp_dir().join("epubtomp3-model-store-test"));
    let error = store.install(&MODELS[0], None, None).await.unwrap_err();
    assert!(matches!(error, ModelStoreError::MissingUrl));
}

#[tokio::test]
async fn rejects_insecure_install_before_network_access() {
    let root = tempfile::tempdir().unwrap();
    let store = ModelStore::new(root.path());
    let checksum = "0".repeat(64);
    let error = store
        .install(
            &MODELS[0],
            Some("http://example.invalid/model"),
            Some(&checksum),
        )
        .await
        .unwrap_err();
    assert!(matches!(error, ModelStoreError::InsecureUrl));
}

#[tokio::test]
async fn reports_missing_metadata_without_error() {
    let root = tempfile::tempdir().unwrap();
    let store = ModelStore::new(root.path());
    assert_eq!(store.installed_metadata("missing").await.unwrap(), None);
}

#[tokio::test]
async fn remove_is_idempotent() {
    let root = tempfile::tempdir().unwrap();
    let store = ModelStore::new(root.path());
    store.remove("missing").await.unwrap();
}

#[tokio::test]
async fn remove_preserves_unrelated_model_directories() {
    let root = tempfile::tempdir().unwrap();
    let selected = root.path().join("model-a");
    let unrelated = root.path().join("model-b");
    tokio::fs::create_dir_all(&selected).await.unwrap();
    tokio::fs::create_dir_all(&unrelated).await.unwrap();
    tokio::fs::write(selected.join("model.onnx"), b"remove")
        .await
        .unwrap();
    tokio::fs::write(unrelated.join("model.onnx"), b"preserve")
        .await
        .unwrap();
    let store = ModelStore::new(root.path());

    store.remove("model-a").await.unwrap();

    assert!(!selected.exists());
    assert_eq!(
        tokio::fs::read(unrelated.join("model.onnx")).await.unwrap(),
        b"preserve"
    );
}

#[tokio::test]
async fn remove_rejects_paths_outside_the_model_root() {
    let root = tempfile::tempdir().unwrap();
    let store = ModelStore::new(root.path());

    let error = store.remove("../unrelated").await.unwrap_err();

    assert!(matches!(error, ModelStoreError::InvalidModelId(_)));
}

#[cfg(unix)]
#[tokio::test]
async fn remove_unlinks_a_model_symlink_without_following_it() {
    let root = tempfile::tempdir().unwrap();
    let unrelated = tempfile::tempdir().unwrap();
    let marker = unrelated.path().join("preserve.txt");
    tokio::fs::write(&marker, b"preserve").await.unwrap();
    std::os::unix::fs::symlink(unrelated.path(), root.path().join("model-a")).unwrap();
    let store = ModelStore::new(root.path());

    store.remove("model-a").await.unwrap();

    assert!(!root.path().join("model-a").exists());
    assert_eq!(tokio::fs::read(marker).await.unwrap(), b"preserve");
}

#[tokio::test]
async fn manifest_rejects_empty_artifact_list_without_network_access() {
    let root = tempfile::tempdir().unwrap();
    let store = ModelStore::new(root.path());
    let manifest = ModelManifest {
        model_id: "pt_BR-faber-medium".to_owned(),
        revision: None,
        artifacts: Vec::new(),
    };
    let error = store.install_manifest(&manifest).await.unwrap_err();
    assert!(matches!(error, ModelStoreError::EmptyManifest));
}

#[tokio::test]
async fn manifest_rejects_path_traversal_before_network_access() {
    let root = tempfile::tempdir().unwrap();
    let store = ModelStore::new(root.path());
    let manifest = ModelManifest {
        model_id: "pt_BR-faber-medium".to_owned(),
        revision: None,
        artifacts: vec![ModelArtifact {
            name: "../escape.bin".to_owned(),
            url: "https://example.invalid/model".to_owned(),
            sha256: "0".repeat(64),
        }],
    };
    let error = store.install_manifest(&manifest).await.unwrap_err();
    assert!(matches!(error, ModelStoreError::InvalidArtifactName(_)));
}

#[tokio::test]
async fn manifest_rejects_insecure_url_before_network_access() {
    let root = tempfile::tempdir().unwrap();
    let store = ModelStore::new(root.path());
    let manifest = ModelManifest {
        model_id: "pt_BR-faber-medium".to_owned(),
        revision: None,
        artifacts: vec![ModelArtifact {
            name: "model.onnx".to_owned(),
            url: "http://example.invalid/model".to_owned(),
            sha256: "0".repeat(64),
        }],
    };
    let error = store.install_manifest(&manifest).await.unwrap_err();
    assert!(matches!(error, ModelStoreError::InsecureUrl));
}

#[test]
fn a_voice_is_installed_only_with_both_verified_artifacts() {
    let root = tempfile::tempdir().unwrap();
    let store = ModelStore::new(root.path());
    let directory = root.path().join("test-piper");
    std::fs::create_dir_all(&directory).unwrap();
    let model = b"test model artifact";
    let config = b"{\"audio\":{\"sample_rate\":22050}}";
    let manifest = ModelManifest {
        model_id: "test-piper".into(),
        revision: None,
        artifacts: vec![
            ModelArtifact {
                name: "model.onnx".into(),
                url: "https://example.invalid/model".into(),
                sha256: hex::encode(Sha256::digest(model)),
            },
            ModelArtifact {
                name: "model.onnx.json".into(),
                url: "https://example.invalid/config".into(),
                sha256: hex::encode(Sha256::digest(config)),
            },
        ],
    };
    std::fs::write(directory.join("model.onnx"), model).unwrap();
    assert!(!store.is_manifest_installed(&manifest).unwrap());
    std::fs::write(directory.join("model.onnx.json"), config).unwrap();
    assert!(store.is_manifest_installed(&manifest).unwrap());
    std::fs::write(
        directory.join("model.onnx.json"),
        b"corrupted configuration",
    )
    .unwrap();
    assert!(!store.is_manifest_installed(&manifest).unwrap());
}

#[test]
fn builds_verified_manifest_from_catalog() {
    let manifest = ModelStore::catalog_manifest("pt_BR-faber-medium").unwrap();
    assert_eq!(manifest.artifacts.len(), 2);
    assert_eq!(manifest.artifacts[0].sha256.len(), 64);
    assert_eq!(
        manifest.revision.as_deref(),
        crate::model_catalog::model_revision(
            MODELS
                .iter()
                .find(|model| model.id == "pt_BR-faber-medium")
                .unwrap()
        )
        .as_deref()
    );
}

#[test]
fn piper_catalog_manifests_use_one_immutable_snapshot() {
    let retrained = "https://huggingface.co/rhasspy/piper-voices/resolve/670c4b326e8dfbdbbe6c14a9c5f56d4bb93dcd05/";
    let unchanged = "https://huggingface.co/rhasspy/piper-voices/resolve/c10ece1aade47bb51c153c893d14e5bf8e5b7117/";
    for (model_id, folder, snapshot) in [
        ("pt_BR-faber-medium", "pt/pt_BR/faber/medium", retrained),
        ("pt_BR-cadu-medium", "pt/pt_BR/cadu/medium", retrained),
        ("en_US-ljspeech-high", "en/en_US/ljspeech/high", unchanged),
    ] {
        let manifest = ModelStore::catalog_manifest(model_id).unwrap();
        assert_eq!(manifest.model_id, model_id);
        assert_eq!(manifest.artifacts.len(), 2);
        for artifact in &manifest.artifacts {
            let extension = if artifact.name.ends_with(".json") {
                "onnx.json"
            } else {
                "onnx"
            };
            assert_eq!(
                artifact.url,
                format!("{snapshot}{folder}/{model_id}.{extension}?download=true")
            );
            assert_eq!(artifact.sha256.len(), 64);
        }
        assert_eq!(manifest.artifacts[0].name, "model.onnx");
        assert_eq!(manifest.artifacts[1].name, "model.onnx.json");
    }
}

#[test]
fn pinned_faber_manifest_preserves_verified_voice_identity() {
    let model_id = "pt_BR-faber-medium";
    let manifest = ModelStore::catalog_manifest(model_id).unwrap();
    let descriptor = MODELS.iter().find(|model| model.id == model_id).unwrap();
    let expected = [
        (
            63_221_984,
            "75e913eb463db0b6ac7ddf68d3e4c9ac19ace36dc3b710a81039b448352b8ffc",
        ),
        (
            6_257,
            "6b6801319e5a70aa4d75c63343515f55d1cd671ecd1ac511586bc16216812261",
        ),
    ];
    assert_eq!(manifest.artifacts.len(), expected.len());
    for (index, (bytes, hash)) in expected.into_iter().enumerate() {
        assert_eq!(manifest.artifacts[index].sha256, hash);
        assert_eq!(descriptor.artifacts[index].bytes, bytes);
    }
}

#[test]
fn explicit_low_piper_installation_plans_pinned_artifacts_by_id() {
    let root = tempfile::tempdir().unwrap();
    for id in ["pt_BR-edresson-low", "en_US-lessac-low"] {
        let manifest = ModelStore::catalog_manifest(id).unwrap();
        assert_eq!(manifest.model_id, id);
        assert!(manifest.artifacts.iter().all(|artifact| artifact
            .url
            .contains("/resolve/c10ece1aade47bb51c153c893d14e5bf8e5b7117/")));
        assert_eq!(manifest.artifacts.len(), 2);
        let mut operation =
            ModelInstallOperation::begin_catalog(root.path(), id, u64::MAX, Default::default())
                .unwrap();
        let plan = operation.plan();
        assert!(plan.ready);
        assert_eq!(plan.revision, manifest.revision);
        assert_eq!(plan.artifacts[0].sha256, manifest.artifacts[0].sha256);
        assert_eq!(plan.artifacts[1].sha256, manifest.artifacts[1].sha256);
        operation.cancel().unwrap();
        assert!(!root.path().join(id).exists());
    }
    assert!(matches!(
        ModelStore::catalog_manifest("unknown-low"),
        Err(ModelStoreError::UnknownModel(_))
    ));
}

#[test]
fn rejects_unknown_catalog_model() {
    assert!(matches!(
        ModelStore::catalog_manifest("missing"),
        Err(ModelStoreError::UnknownModel(_))
    ));
}

fn inspection_manifest() -> (ModelManifest, Vec<(&'static str, &'static [u8])>) {
    let artifacts = vec![
        ("model.onnx", b"verified model bytes".as_slice()),
        (
            "model.onnx.json",
            b"{\"audio\":{\"sample_rate\":22050}}".as_slice(),
        ),
    ];
    let manifest = ModelManifest {
        model_id: "inspection-fixture".into(),
        revision: Some("current-revision".into()),
        artifacts: artifacts
            .iter()
            .map(|(name, bytes)| ModelArtifact {
                name: (*name).into(),
                // Inspection is deliberately offline and must never use this URL.
                url: format!("https://127.0.0.1:1/{name}"),
                sha256: hex::encode(Sha256::digest(bytes)),
            })
            .collect(),
    };
    (manifest, artifacts)
}

fn write_inspection_metadata(
    directory: &std::path::Path,
    manifest: &ModelManifest,
    revision: &str,
) {
    let metadata = serde_json::json!({
        "id": manifest.model_id,
        "revision": revision,
        "artifacts": manifest.artifacts.iter().map(|artifact| serde_json::json!({
            "path": artifact.name,
            "sha256": artifact.sha256,
        })).collect::<Vec<_>>(),
    });
    std::fs::write(directory.join("metadata.json"), metadata.to_string()).unwrap();
}

#[test]
fn inspection_distinguishes_missing_corrupted_stale_and_verified_without_network() {
    let root = tempfile::tempdir().unwrap();
    let store = ModelStore::new(root.path());
    let (manifest, artifacts) = inspection_manifest();

    assert_eq!(
        store.inspect_manifest(&manifest).unwrap().state,
        InstalledModelState::Missing
    );
    assert!(!store.is_manifest_installed(&manifest).unwrap());

    let directory = root.path().join(&manifest.model_id);
    std::fs::create_dir_all(&directory).unwrap();
    std::fs::write(directory.join(artifacts[0].0), artifacts[0].1).unwrap();
    assert_eq!(
        store.inspect_manifest(&manifest).unwrap().state,
        InstalledModelState::Missing
    );
    assert!(!store.is_manifest_installed(&manifest).unwrap());

    std::fs::write(directory.join(artifacts[1].0), b"corrupted config").unwrap();
    write_inspection_metadata(&directory, &manifest, "current-revision");
    assert_eq!(
        store.inspect_manifest(&manifest).unwrap().state,
        InstalledModelState::Corrupted
    );
    assert!(!store.is_manifest_installed(&manifest).unwrap());

    let previous_config = b"{\"audio\":{\"sample_rate\":16000}}";
    std::fs::write(directory.join(artifacts[1].0), previous_config).unwrap();
    let stale_metadata = serde_json::json!({
        "id": manifest.model_id,
        "revision": "previous-revision",
        "artifacts": [
            {
                "path": manifest.artifacts[0].name,
                "sha256": manifest.artifacts[0].sha256,
            },
            {
                "path": manifest.artifacts[1].name,
                "sha256": hex::encode(Sha256::digest(previous_config)),
            },
        ],
    });
    std::fs::write(directory.join("metadata.json"), stale_metadata.to_string()).unwrap();
    let stale = store.inspect_manifest(&manifest).unwrap();
    assert_eq!(stale.state, InstalledModelState::StaleRevision);
    assert_eq!(
        stale.verified_revision.as_deref(),
        Some("previous-revision")
    );
    assert_eq!(
        stale.installed_bytes,
        Some(artifacts[0].1.len() as u64 + previous_config.len() as u64)
    );
    assert!(!store.is_manifest_installed(&manifest).unwrap());

    std::fs::write(directory.join(artifacts[1].0), artifacts[1].1).unwrap();
    write_inspection_metadata(&directory, &manifest, "current-revision");
    let verified = store.inspect_manifest(&manifest).unwrap();
    assert_eq!(verified.state, InstalledModelState::Verified);
    assert_eq!(
        verified.verified_revision.as_deref(),
        manifest.revision.as_deref()
    );
    assert_eq!(
        verified.installed_bytes,
        Some(artifacts.iter().map(|(_, bytes)| bytes.len() as u64).sum())
    );
    assert!(store.is_manifest_installed(&manifest).unwrap());
}

#[test]
fn inspection_treats_an_invalid_receipt_as_corrupted_without_exposing_paths() {
    let root = tempfile::tempdir().unwrap();
    let store = ModelStore::new(root.path());
    let (manifest, artifacts) = inspection_manifest();
    let directory = root.path().join(&manifest.model_id);
    std::fs::create_dir_all(&directory).unwrap();
    for (name, bytes) in artifacts {
        std::fs::write(directory.join(name), bytes).unwrap();
    }
    std::fs::write(directory.join("metadata.json"), "not-json").unwrap();

    let inspection = store.inspect_manifest(&manifest).unwrap();
    assert_eq!(inspection.state, InstalledModelState::Corrupted);
    assert_eq!(inspection.verified_revision, None);
    assert_eq!(inspection.installed_bytes, None);
    assert!(store.is_manifest_installed(&manifest).unwrap());
}

// The Models screen takes one snapshot per catalogue language, and each one inspects every model.
#[test]
fn inspecting_an_unchanged_model_again_does_not_rehash_it() {
    let root = tempfile::tempdir().unwrap();
    let store = ModelStore::new(root.path());
    let (manifest, artifacts) = inspection_manifest();
    let directory = root.path().join(&manifest.model_id);
    std::fs::create_dir_all(&directory).unwrap();
    for (name, bytes) in &artifacts {
        std::fs::write(directory.join(name), bytes).unwrap();
    }
    write_inspection_metadata(&directory, &manifest, "current-revision");
    // A file written this instant is never trusted from memory.
    std::thread::sleep(std::time::Duration::from_millis(1_100));
    let hashed = || model_inspection::HASHED_FILES.with(std::cell::Cell::get);
    let state = || store.inspect_manifest(&manifest).unwrap().state;

    let before = hashed();
    for _ in 0..40 {
        assert_eq!(state(), InstalledModelState::Verified);
    }
    assert_eq!(hashed() - before, artifacts.len());

    let same_length = vec![b'x'; artifacts[0].1.len()];
    std::fs::write(directory.join(artifacts[0].0), same_length).unwrap();
    assert_eq!(state(), InstalledModelState::Corrupted);
}
