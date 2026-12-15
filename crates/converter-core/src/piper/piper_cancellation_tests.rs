use super::*;
use std::time::Instant;

#[test]
fn cancellation_during_encoding_preserves_previous_audio() {
    let fixture = tempfile::tempdir().unwrap();
    let wav = fixture.path().join("input.wav");
    let output = fixture.path().join("audio.mp3");
    super::tests::write_test_wav(&wav);
    fs::write(&output, b"previous audio").unwrap();
    let probes = std::sync::atomic::AtomicUsize::new(0);
    let result = piper_wav_validation::publish_piper_audio_cancellable(&wav, &output, &|| {
        probes.fetch_add(1, std::sync::atomic::Ordering::SeqCst) > 0
    });
    assert!(matches!(result, Err(PiperError::Cancelled)));
    assert_eq!(fs::read(output).unwrap(), b"previous audio");
    assert_eq!(fs::read_dir(fixture.path()).unwrap().count(), 2);
}

#[test]
fn model_transaction_wait_respects_deadline_without_poisoning_lock() {
    let held = piper_runtime_registry::MODEL_TRANSACTION
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    let parent = CancellationToken::default();
    let request = parent.with_timeout(Duration::from_millis(20));
    let started = Instant::now();
    assert!(matches!(
        piper_runtime_registry::cancellable_transaction(&request),
        Err(PiperError::Cancelled)
    ));
    assert!(started.elapsed() < Duration::from_millis(250));
    assert!(request.timed_out());
    assert!(!parent.is_cancelled());
    drop(held);
    assert!(piper_runtime_registry::cancellable_transaction(&parent).is_ok());
}

#[test]
fn child_deadline_cannot_extend_parent_and_user_cancellation_reaches_children() {
    let parent = CancellationToken::default();
    let expired = parent.with_timeout(Duration::ZERO);
    assert!(expired.with_timeout(Duration::from_secs(60)).is_cancelled());
    let active = parent.with_timeout(Duration::from_secs(60));
    assert!(!active.is_cancelled());
    parent.cancel();
    assert!(active.is_cancelled());
    assert!(!active.timed_out());
}

#[test]
fn a_panicking_runtime_does_not_end_piper_for_the_rest_of_the_run() {
    use super::piper_runtime_registry::{cancellable_transaction, MODEL_TRANSACTION};
    let _ = std::thread::spawn(|| {
        let _guard = MODEL_TRANSACTION.lock().unwrap();
        panic!("adapter panicked inside a model transaction");
    })
    .join();
    assert!(MODEL_TRANSACTION.is_poisoned());
    let token = CancellationToken::default();
    assert!(
        cancellable_transaction(&token).is_ok(),
        "one panicked segment must not fail every later segment"
    );
    MODEL_TRANSACTION.clear_poison();
}

struct FailingRuntime(PiperError);

impl PiperRuntime for FailingRuntime {
    fn status(&self) -> PiperRuntimeStatus {
        PiperRuntimeStatus {
            runtime_loaded: true,
            model_available: true,
            abi_compatible: true,
            engine_ready: true,
        }
    }
    fn init(&self, _: &Path, _: &Path) -> Result<(), PiperError> {
        Ok(())
    }
    fn synthesize(
        &self,
        _: &str,
        _: &Path,
        _: &(dyn Fn() -> bool + Sync),
    ) -> Result<(), PiperError> {
        Err(self.0.clone())
    }
    fn shutdown(&self) {}
    fn supports_explicit_model_paths(&self) -> bool {
        true
    }
}

/// Every way the engine can fail in the middle of a job (ONNX session, phonemizer data, a NUL in
/// the text, an empty or unreadable result, a panic) must put its own message in the device log.
#[test]
fn every_plausible_segment_failure_writes_its_error_text_to_the_device_log() {
    let logs = tempfile::tempdir().unwrap();
    crate::device_log::install(crate::device_log::DeviceLog::open(logs.path(), "test").unwrap());
    let failures = [
        PiperError::Synthesis(
            "ONNX Runtime: Non-zero status code returned while running Conv".into(),
        ),
        PiperError::Synthesis("espeak-ng data directory is missing: espeak-ng-data".into()),
        PiperError::Synthesis("nul byte found in provided data at position: 12".into()),
        PiperError::Synthesis(
            "Piper synthesis panicked: index out of bounds; the session was reset".into(),
        ),
        PiperError::Synthesis(
            "Piper session was reset after an earlier internal failure; retry".into(),
        ),
        PiperError::Synthesis("Piper returned empty audio".into()),
        PiperError::InvalidWav("wav header is truncated".into()),
    ];
    for failure in failures {
        let root = tempfile::tempdir().unwrap();
        let namespace = root.path().join("voice");
        fs::create_dir(&namespace).unwrap();
        fs::write(namespace.join("voice.onnx"), b"model").unwrap();
        fs::write(
            namespace.join("voice.json"),
            br#"{"audio":{"quality":"medium"}}"#,
        )
        .unwrap();
        let prepared = PreparedPiperModel::prepare(
            root.path(),
            "voice",
            Path::new("voice.onnx"),
            Path::new("voice.json"),
            Arc::new(FailingRuntime(failure.clone())),
        )
        .unwrap();
        let output = root.path().join("segment.wav");
        assert_eq!(
            prepared
                .synthesize("Some segment text.", &output, &CancellationToken::default())
                .unwrap_err(),
            failure
        );
        let log = fs::read_to_string(logs.path().join("device.log")).unwrap();
        let text = failure.to_string();
        assert!(log.contains("segment_failed"), "{log}");
        assert!(
            log.contains(&text.replace('"', "\\\"")),
            "{text} missing from {log}"
        );
        assert!(
            !log.contains("Some segment text"),
            "book text must not be logged"
        );
    }
}
