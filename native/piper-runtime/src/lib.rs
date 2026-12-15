use std::ffi::c_char;

mod ffi_boundary;

/// The punctuation-silence planner is self-contained; compiling it here runs its unit tests
/// with the workspace (the vendored `piper-rs` package is not a workspace member).
#[cfg(test)]
#[allow(dead_code)]
#[path = "../../vendor/piper-rs/src/pauses.rs"]
mod punctuation_pauses;
/// Likewise the silent-edge trimming that keeps a piece's own padding out of the pauses.
#[cfg(test)]
#[allow(dead_code)]
#[path = "../../vendor/piper-rs/src/edges.rs"]
mod silent_edges;
use std::fs;
use std::path::Path;
use std::sync::atomic::{AtomicBool, Ordering};

#[cfg(all(feature = "onnxruntime", not(feature = "piper-inference")))]
use ort::{ep, session::Session};
#[cfg(feature = "piper-inference")]
use piper_rs::Piper;

static SESSION_IDENTITY: std::sync::Mutex<Option<String>> = std::sync::Mutex::new(None);
static INITIALIZED: AtomicBool = AtomicBool::new(false);

#[cfg(feature = "piper-inference")]
static RUNTIME: std::sync::OnceLock<std::sync::Mutex<Option<Piper>>> = std::sync::OnceLock::new();

/// Applies the host's synthesis performance profile to Piper sessions loaded afterwards.
#[cfg(feature = "piper-inference")]
pub fn configure_session_performance(intra_op_threads: Option<usize>, pool_thread_setup: fn()) {
    piper_rs::threads::configure(intra_op_threads, pool_thread_setup);
}

#[cfg(feature = "piper-inference")]
pub fn set_espeak_data_directory(path: &Path) -> Result<(), String> {
    espeak_rs::set_espeak_data_directory(path).map_err(|error| error.to_string())
}

fn error(buffer: *mut c_char, length: u32, message: &str) {
    if buffer.is_null() || length == 0 {
        return;
    }
    let bytes = message.as_bytes();
    let copy_len = bytes.len().min(length as usize - 1);
    unsafe {
        std::ptr::copy_nonoverlapping(bytes.as_ptr(), buffer.cast::<u8>(), copy_len);
        *buffer.add(copy_len) = 0;
    }
}

#[repr(C)]
pub struct piper_runtime_status_t {
    pub runtime_loaded: u8,
    pub model_available: u8,
    pub abi_compatible: u8,
    pub engine_ready: u8,
}

#[no_mangle]
pub extern "C" fn piper_runtime_status() -> piper_runtime_status_t {
    ffi_boundary::guard(
        piper_runtime_status_t {
            runtime_loaded: 0,
            model_available: 0,
            abi_compatible: 0,
            engine_ready: 0,
        },
        || {
            let ready = INITIALIZED.load(Ordering::Acquire);
            piper_runtime_status_t {
                runtime_loaded: u8::from(
                    cfg!(feature = "piper-inference") && cfg!(feature = "onnxruntime"),
                ),
                model_available: u8::from(ready),
                abi_compatible: 1,
                engine_ready: u8::from(
                    ready && cfg!(feature = "piper-inference") && cfg!(feature = "onnxruntime"),
                ),
            }
        },
    )
}

/// Reports that the embedded runtime ABI is available to platform loaders.
#[no_mangle]
pub extern "C" fn piper_runtime_register_core() -> i32 {
    ffi_boundary::guard(0, || {
        i32::from(cfg!(feature = "piper-inference") && cfg!(feature = "onnxruntime"))
    })
}

#[no_mangle]
pub extern "C" fn piper_runtime_init(
    model: *const c_char,
    config: *const c_char,
    error_buffer: *mut c_char,
    error_len: u32,
) -> i32 {
    let result = ffi_boundary::guard(Err("Piper runtime initialization panicked".into()), || {
        let model = unsafe { ffi_boundary::input(model, "model") }?;
        let config = unsafe { ffi_boundary::input(config, "config") }?;
        if !Path::new(model).is_file() {
            return Err("Piper model is missing".to_owned());
        }
        if !Path::new(config).is_file() {
            return Err("Piper voice config is missing".to_owned());
        }
        let identity = [model, config]
            .iter()
            .map(|path| {
                let metadata = fs::metadata(path).map_err(|e| e.to_string())?;
                Ok(format!(
                    "{}:{}:{:?}",
                    path,
                    metadata.len(),
                    metadata.modified().map_err(|e| e.to_string())?
                ))
            })
            .collect::<Result<Vec<_>, String>>()?
            .join("|");
        let mut selected = SESSION_IDENTITY
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner());
        if INITIALIZED.load(Ordering::Acquire) && selected.as_deref() == Some(identity.as_str()) {
            return Ok(());
        }
        let config_data = fs::read_to_string(config)
            .map_err(|error| format!("Piper voice config cannot be read: {error}"))?;
        let config_json: serde_json::Value = serde_json::from_str(&config_data)
            .map_err(|error| format!("Piper voice config is invalid JSON: {error}"))?;
        let sample_rate = config_json
            .pointer("/audio/sample_rate")
            .and_then(serde_json::Value::as_u64)
            .ok_or_else(|| "Piper voice config has no audio.sample_rate".to_owned())?;
        if sample_rate == 0 {
            return Err("Piper voice config has an invalid sample rate".to_owned());
        }
        #[cfg(all(feature = "onnxruntime", not(feature = "piper-inference")))]
        {
            let _session = Session::builder()
                .map_err(|error| error.to_string())?
                .with_execution_providers([ep::CPU::default().build()])
                .map_err(|error| error.to_string())?
                .commit_from_file(model)
                .map_err(|error| error.to_string())?;
        }
        #[cfg(feature = "piper-inference")]
        {
            let piper = Piper::new(Path::new(model), Path::new(config))
                .map_err(|error| error.to_string())?;
            RUNTIME
                .get_or_init(|| std::sync::Mutex::new(None))
                .lock()
                .map_err(|_| "Piper runtime lock poisoned".to_owned())?
                .replace(piper);
        }
        *selected = Some(identity);
        Ok::<(), String>(())
    });
    match result {
        Ok(()) => {
            INITIALIZED.store(true, Ordering::Release);
            1
        }
        Err(message) => {
            error(error_buffer, error_len, &message);
            0
        }
    }
}

#[no_mangle]
pub extern "C" fn piper_synthesize(
    text: *const c_char,
    output: *const c_char,
    error_buffer: *mut c_char,
    error_len: u32,
) -> i32 {
    let result = ffi_boundary::guard(Err("Piper synthesis panicked".into()), || {
        if !INITIALIZED.load(Ordering::Acquire) {
            return Err("Piper runtime is not initialized".to_owned());
        }
        let text = unsafe { ffi_boundary::input(text, "text") }?;
        let output_path = unsafe { ffi_boundary::input(output, "output") }?;
        #[cfg(feature = "piper-inference")]
        {
            synthesize_cancellable(text, Path::new(output_path), &|| false)
        }
        #[cfg(not(feature = "piper-inference"))]
        {
            let _ = output_path;
            synthesize_cancellable(text, Path::new(""), &|| false)
        }
    });
    match result {
        Ok(()) => 1,
        Err(message) => {
            error(error_buffer, error_len, &message);
            0
        }
    }
}

/// Rust adapters carry request cancellation without changing the legacy C ABI.
pub fn synthesize_cancellable(
    text: &str,
    output: &Path,
    cancelled: &(dyn Fn() -> bool + Sync),
) -> Result<(), String> {
    std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
        synthesize_cancellable_inner(text, output, cancelled)
    }))
    .unwrap_or_else(|payload| {
        // A panic inside inference leaves the session in an unknown state and poisons its lock:
        // drop it so the next request reloads the model instead of failing for the whole run.
        reset_session();
        Err(format!(
            "Piper synthesis panicked: {}; the session was reset",
            panic_text(payload.as_ref())
        ))
    })
}

/// The text a panic carried, so the device log says why synthesis stopped.
fn panic_text(payload: &(dyn std::any::Any + Send)) -> String {
    payload
        .downcast_ref::<&str>()
        .map(|text| (*text).to_owned())
        .or_else(|| payload.downcast_ref::<String>().cloned())
        .unwrap_or_else(|| "unknown panic".to_owned())
}

/// Forgets the loaded session and clears lock poisoning, so the next `piper_runtime_init`
/// loads the model again. Unlike shutdown it also recovers from a poisoned lock.
fn reset_session() {
    INITIALIZED.store(false, Ordering::Release);
    SESSION_IDENTITY
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
        .take();
    SESSION_IDENTITY.clear_poison();
    #[cfg(feature = "piper-inference")]
    if let Some(runtime) = RUNTIME.get() {
        runtime
            .lock()
            .unwrap_or_else(|poisoned| poisoned.into_inner())
            .take();
        runtime.clear_poison();
    }
}

fn synthesize_cancellable_inner(
    text: &str,
    output: &Path,
    cancelled: &(dyn Fn() -> bool + Sync),
) -> Result<(), String> {
    if cancelled() {
        return Err("Piper synthesis cancelled".into());
    }
    if !INITIALIZED.load(Ordering::Acquire) {
        return Err("Piper runtime is not initialized".into());
    }
    if text.trim().is_empty() {
        return Err("Piper synthesis text is empty".into());
    }
    #[cfg(feature = "piper-inference")]
    {
        let runtime = RUNTIME
            .get()
            .ok_or_else(|| "Piper inference runtime is not initialized".to_owned())?;
        let mut runtime = loop {
            if cancelled() {
                return Err("Piper synthesis cancelled".into());
            }
            match runtime.try_lock() {
                Ok(guard) => break guard,
                Err(std::sync::TryLockError::Poisoned(held)) => {
                    // The error still owns the lock guard: release it before resetting.
                    drop(held);
                    reset_session();
                    return Err(
                        "Piper session was reset after an earlier internal failure; retry".into(),
                    );
                }
                Err(std::sync::TryLockError::WouldBlock) => {
                    std::thread::sleep(std::time::Duration::from_millis(10))
                }
            }
        };
        let piper = runtime
            .as_mut()
            .ok_or_else(|| "Piper inference runtime is not initialized".to_owned())?;
        let (samples, sample_rate, marks) = piper
            .create_marked(text, false, None, None, None, None, cancelled)
            .map_err(|error| error.to_string())?;
        if cancelled() {
            return Err("Piper synthesis cancelled".into());
        }
        return write_wav(output, &samples, sample_rate, &marks);
    }
    #[cfg(not(feature = "piper-inference"))]
    {
        let _ = output;
        Err("Piper phonemizer/inference pipeline is not linked".into())
    }
}

#[no_mangle]
pub extern "C" fn piper_runtime_shutdown() {
    ffi_boundary::guard((), || {
        INITIALIZED.store(false, Ordering::Release);
        if let Ok(mut identity) = SESSION_IDENTITY.lock() {
            identity.take();
        }
        #[cfg(feature = "piper-inference")]
        if let Some(runtime) = RUNTIME.get() {
            if let Ok(mut runtime) = runtime.lock() {
                runtime.take();
            }
        }
    })
}

#[cfg(feature = "piper-inference")]
fn write_wav(
    path: &Path,
    samples: &[f32],
    sample_rate: u32,
    marks: &[(usize, f64)],
) -> Result<(), String> {
    if samples.is_empty() || sample_rate == 0 {
        return Err("Piper returned empty audio".to_owned());
    }
    let pcm: Vec<i16> = samples
        .iter()
        .map(|sample| (sample.clamp(-1.0, 1.0) * i16::MAX as f32) as i16)
        .collect();
    let data_len = (pcm.len() * 2) as u32;
    let mut bytes = Vec::with_capacity(44 + data_len as usize);
    bytes.extend_from_slice(b"RIFF");
    bytes.extend_from_slice(&(36 + data_len).to_le_bytes());
    bytes.extend_from_slice(b"WAVEfmt ");
    bytes.extend_from_slice(&16u32.to_le_bytes());
    bytes.extend_from_slice(&1u16.to_le_bytes());
    bytes.extend_from_slice(&1u16.to_le_bytes());
    bytes.extend_from_slice(&sample_rate.to_le_bytes());
    bytes.extend_from_slice(&(sample_rate * 2).to_le_bytes());
    bytes.extend_from_slice(&2u16.to_le_bytes());
    bytes.extend_from_slice(&16u16.to_le_bytes());
    bytes.extend_from_slice(b"data");
    bytes.extend_from_slice(&data_len.to_le_bytes());
    for sample in pcm {
        bytes.extend_from_slice(&sample.to_le_bytes());
    }
    append_sentence_marks(&mut bytes, marks);
    fs::write(path, bytes).map_err(|error| format!("Cannot write Piper WAV: {error}"))
}

/// A private `pmrk` RIFF chunk, which WAV readers skip: the text offset and time where each
/// later sentence starts.
#[cfg(feature = "piper-inference")]
fn append_sentence_marks(bytes: &mut Vec<u8>, marks: &[(usize, f64)]) {
    if marks.is_empty() {
        return;
    }
    let entries: Vec<_> = marks
        .iter()
        .map(|(offset, start)| serde_json::json!({"textOffset": offset, "audioStart": start}))
        .collect();
    let json = serde_json::Value::from(entries).to_string().into_bytes();
    bytes.extend_from_slice(b"pmrk");
    bytes.extend_from_slice(&(json.len() as u32).to_le_bytes());
    bytes.extend_from_slice(&json);
    if json.len() % 2 != 0 {
        bytes.push(0);
    }
    let riff = (bytes.len() - 8) as u32;
    bytes[4..8].copy_from_slice(&riff.to_le_bytes());
}

#[cfg(test)]
mod tests {
    use super::piper_synthesize;
    use std::ffi::CString;

    /// The session (`RUNTIME`, `INITIALIZED`) is process-global: tests that touch it run one at a time.
    static SESSION_TESTS: std::sync::Mutex<()> = std::sync::Mutex::new(());

    fn session_test_lock() -> std::sync::MutexGuard<'static, ()> {
        SESSION_TESTS.lock().unwrap_or_else(|e| e.into_inner())
    }

    #[test]
    fn a_panic_message_reaches_the_error_text() {
        let text =
            std::panic::catch_unwind(|| panic!("byte index 7 is not a char boundary")).unwrap_err();
        assert_eq!(
            super::panic_text(text.as_ref()),
            "byte index 7 is not a char boundary"
        );
        let owned = std::panic::catch_unwind(|| panic!("{}", String::from("owned"))).unwrap_err();
        assert_eq!(super::panic_text(owned.as_ref()), "owned");
    }

    /// A panic while holding the session lock used to leave every later segment failing with
    /// "lock poisoned" until the app restarted (a Piper failure in the middle of a job).
    #[cfg(feature = "piper-inference")]
    #[test]
    fn a_poisoned_session_is_reset_so_the_next_request_can_reload_it() {
        let _serial = session_test_lock();
        use std::sync::atomic::Ordering;
        super::INITIALIZED.store(true, Ordering::Release);
        let runtime = super::RUNTIME.get_or_init(|| std::sync::Mutex::new(None));
        let _ = std::thread::spawn(|| {
            let _guard = super::RUNTIME.get().unwrap().lock().unwrap();
            panic!("inference panicked while holding the session");
        })
        .join();
        assert!(runtime.is_poisoned());

        let output = std::env::temp_dir().join(format!("piper-poison-{}.wav", std::process::id()));
        let error = super::synthesize_cancellable("Hello there.", &output, &|| false).unwrap_err();
        assert!(error.contains("reset"), "{error}");
        assert!(
            !runtime.is_poisoned(),
            "the lock stays poisoned for the whole run"
        );
        assert!(
            !super::INITIALIZED.load(Ordering::Acquire),
            "the next init must reload the model"
        );
        let again = super::synthesize_cancellable("Hello there.", &output, &|| false).unwrap_err();
        assert!(again.contains("not initialized"), "{again}");
    }
    use std::path::PathBuf;

    #[test]
    fn failed_synthesis_does_not_create_partial_output() {
        let _serial = session_test_lock();
        let output = std::env::temp_dir().join(format!(
            "piper-runtime-no-partial-output-{}-{}.wav",
            std::process::id(),
            unique_suffix()
        ));
        let text = CString::new("test").unwrap();
        let output_c = CString::new(output.to_string_lossy().as_bytes()).unwrap();
        let mut error = [0_i8; 256];

        let result = piper_synthesize(
            text.as_ptr(),
            output_c.as_ptr(),
            error.as_mut_ptr(),
            error.len() as u32,
        );

        assert_eq!(result, 0);
        assert!(!PathBuf::from(&output).exists());
    }

    #[cfg(feature = "heavy-runtime-tests")]
    #[test]
    fn piper_inference_generates_valid_wav_from_vendored_model() {
        let _serial = session_test_lock();
        let root = PathBuf::from(env!("CARGO_MANIFEST_DIR"));
        let models = std::env::var_os("EPUB2MP3_PIPER_TEST_MODEL_ROOT")
            .map(PathBuf::from)
            .unwrap_or_else(|| root.join("../../models/piper"));
        let model = [
            models.join("en_US-lessac-medium.onnx"),
            models.join("pt_BR-faber-medium.onnx"),
        ]
        .into_iter()
        .find(|path| path.is_file())
        .expect("CI must provide a vendored Piper model");
        let config = PathBuf::from(format!("{}.json", model.display()));
        let output = std::env::temp_dir().join(format!(
            "piper-runtime-smoke-{}-{}.wav",
            std::process::id(),
            unique_suffix()
        ));
        let model_c = CString::new(model.to_string_lossy().as_bytes()).unwrap();
        let config_c = CString::new(config.to_string_lossy().as_bytes()).unwrap();
        let text = CString::new("Embedded Piper smoke test.").unwrap();
        let output_c = CString::new(output.to_string_lossy().as_bytes()).unwrap();
        let mut error = [0_i8; 1024];

        let init_result = super::piper_runtime_init(
            model_c.as_ptr(),
            config_c.as_ptr(),
            error.as_mut_ptr(),
            error.len() as u32,
        );
        assert_eq!(init_result, 1, "runtime init failed: {}", c_error(&error));
        let synthesis_result = super::piper_synthesize(
            text.as_ptr(),
            output_c.as_ptr(),
            error.as_mut_ptr(),
            error.len() as u32,
        );
        assert_eq!(synthesis_result, 1, "synthesis failed: {}", c_error(&error));
        let wav = std::fs::read(&output).unwrap();
        assert!(wav.len() > 44);
        assert_eq!(&wav[0..4], b"RIFF");
        assert_eq!(&wav[8..12], b"WAVE");
        assert_predicts_sentence_marks(&model, &output);
        assert_loads_voice_without_duration_node(&config);
        let english = model
            .file_name()
            .is_some_and(|name| name.to_string_lossy().starts_with("en_"));
        let failures: Vec<String> = [
            punctuation_silence_failures(english, &output),
            marks_after_silence_failures(english, &output),
            unpunctuated_text_failures(english, &output),
        ]
        .concat();
        assert!(failures.is_empty(), "{}", failures.join("\n"));
        let cancelled_output = output.with_extension("cancelled.wav");
        let checks = std::sync::atomic::AtomicUsize::new(0);
        let result = super::synthesize_cancellable(
            "An active inference must stop and release its model for the next request.",
            &cancelled_output,
            &|| checks.fetch_add(1, std::sync::atomic::Ordering::SeqCst) >= 4,
        );
        assert!(
            result.is_err(),
            "Cancelled inference unexpectedly succeeded"
        );
        assert!(checks.load(std::sync::atomic::Ordering::SeqCst) >= 5);
        assert!(!cancelled_output.exists());
        super::synthesize_cancellable("The next request still works.", &cancelled_output, &|| {
            false
        })
        .unwrap();
        assert!(std::fs::metadata(&cancelled_output).unwrap().len() > 44);
        std::fs::remove_file(cancelled_output).unwrap();
        super::piper_runtime_shutdown();
        let _ = std::fs::remove_file(output);
    }

    /// The second sentence gets a `pmrk` entry and the installed voice file is only read.
    #[cfg(feature = "heavy-runtime-tests")]
    fn assert_predicts_sentence_marks(model: &std::path::Path, output: &std::path::Path) {
        let before = std::fs::read(model).unwrap();
        super::synthesize_cancellable("Um dia claro. Outro dia calmo.", output, &|| false).unwrap();
        let wav = std::fs::read(output).unwrap();
        let at = wav
            .windows(4)
            .rposition(|bytes| bytes == b"pmrk")
            .expect("The WAV must say where the second sentence starts");
        let length = u32::from_le_bytes(wav[at + 4..at + 8].try_into().unwrap()) as usize;
        let marks: serde_json::Value =
            serde_json::from_slice(&wav[at + 8..at + 8 + length]).unwrap();
        assert_eq!(marks[0]["textOffset"], 14, "{marks}");
        let start = marks[0]["audioStart"].as_f64().unwrap();
        let seconds = (at - 44) as f64 / 2.0 / 22_050.0;
        assert!(start > 0.3 && start < seconds - 0.3, "{start} of {seconds}");
        assert_eq!(
            u32::from_le_bytes(wav[4..8].try_into().unwrap()) as usize + 8,
            wav.len()
        );
        assert!(
            std::fs::read(model).unwrap() == before,
            "The voice changed on disk"
        );
    }

    /// Decoded WAV: samples, rate and the `pmrk` `(text offset, audio seconds)` entries.
    #[cfg(feature = "heavy-runtime-tests")]
    fn decode(path: &std::path::Path) -> (Vec<i16>, u32, Vec<(u64, f64)>) {
        let wav = std::fs::read(path).unwrap();
        let rate = u32::from_le_bytes(wav[24..28].try_into().unwrap());
        let length = u32::from_le_bytes(wav[40..44].try_into().unwrap()) as usize;
        let samples = wav[44..44 + length]
            .chunks_exact(2)
            .map(|pair| i16::from_le_bytes([pair[0], pair[1]]))
            .collect();
        let marks = wav[44 + length..]
            .windows(4)
            .position(|bytes| bytes == b"pmrk")
            .map(|at| {
                let at = 44 + length + at;
                let size = u32::from_le_bytes(wav[at + 4..at + 8].try_into().unwrap()) as usize;
                let json: serde_json::Value =
                    serde_json::from_slice(&wav[at + 8..at + 8 + size]).unwrap();
                json.as_array()
                    .unwrap()
                    .iter()
                    .map(|mark| {
                        (
                            mark["textOffset"].as_u64().unwrap(),
                            mark["audioStart"].as_f64().unwrap(),
                        )
                    })
                    .collect()
            })
            .unwrap_or_default();
        (samples, rate, marks)
    }

    /// `(start seconds, end seconds)` of each run of samples with magnitude up to `floor`
    /// that lasts at least `min_ms`.
    #[cfg(feature = "heavy-runtime-tests")]
    fn quiet_runs(samples: &[i16], rate: u32, floor: u16, min_ms: u32) -> Vec<(f64, f64)> {
        let min = (rate as usize * min_ms as usize) / 1_000;
        let mut runs = Vec::new();
        let mut start = None;
        for (index, sample) in samples.iter().chain(&[i16::MAX]).enumerate() {
            match (sample.unsigned_abs() <= floor, start) {
                (true, None) => start = Some(index),
                (false, Some(begin)) => {
                    if index - begin >= min {
                        runs.push((
                            begin as f64 / f64::from(rate),
                            index as f64 / f64::from(rate),
                        ));
                    }
                    start = None;
                }
                _ => {}
            }
        }
        runs
    }

    #[cfg(feature = "heavy-runtime-tests")]
    fn synthesize_to(text: &str, output: &std::path::Path) -> (Vec<i16>, u32, Vec<(u64, f64)>) {
        super::synthesize_cancellable(text, output, &|| false).unwrap();
        decode(output)
    }

    /// Digital silence is inserted after commas (150 ms) and inside-text sentence ends (300 ms);
    /// the model's own pauses are never exactly zero for that long.
    #[cfg(feature = "heavy-runtime-tests")]
    fn punctuation_silence_failures(english: bool, output: &std::path::Path) -> Vec<String> {
        let text = if english {
            "Alpha walked home, then Beta slept. Gamma woke up? Delta smiled."
        } else {
            "Ana voltou para casa, depois Beto dormiu. Carla acordou? Dora sorriu."
        };
        let (samples, rate, _) = synthesize_to(text, output);
        let exact = quiet_runs(&samples, rate, 0, 140);
        let long = exact.iter().filter(|(a, b)| b - a >= 0.29).count();
        let short = exact.iter().filter(|(a, b)| b - a >= 0.14).count();
        let mut failures = Vec::new();
        if long < 2 {
            failures.push(format!(
                "expected 2 sentence-end silences of 300 ms, got {exact:?}"
            ));
        }
        if short < 3 {
            failures.push(format!(
                "expected comma and sentence silences, got {exact:?}"
            ));
        }
        failures
    }

    /// The sentence onset after inserted silence moves by that silence: the mark lands after
    /// the 300 ms silence ends (an unshifted mark would fall inside or before it), within the
    /// voice's own lead-in (retrained voices keep up to ~170 ms of space phoneme before the
    /// first letter), and shortly before audible speech starts (a stop's closure is quiet).
    #[cfg(feature = "heavy-runtime-tests")]
    fn marks_after_silence_failures(english: bool, output: &std::path::Path) -> Vec<String> {
        const MAX_LEAD_IN: f64 = 0.25;
        const MAX_TO_SPEECH: f64 = 0.2;
        let text = if english {
            "Alpha walked home. Beta slept late."
        } else {
            "Ana voltou para casa. Beto dormiu tarde."
        };
        let (samples, rate, marks) = synthesize_to(text, output);
        let seconds = samples.len() as f64 / f64::from(rate);
        let Some(&(_, start)) = marks.first() else {
            return vec!["no sentence mark".into()];
        };
        let silence = quiet_runs(&samples, rate, 0, 290)
            .into_iter()
            .find(|(_, end)| *end <= start + 0.001 && start - end < MAX_LEAD_IN);
        let speech = quiet_runs(&samples, rate, 64, 20)
            .into_iter()
            .find(|(begin, end)| *begin <= start && start <= *end)
            .map_or(start, |(_, end)| end);
        let mut failures = Vec::new();
        if silence.is_none() || start >= seconds || speech - start > MAX_TO_SPEECH {
            failures.push(format!(
                "mark {start} s must follow a 300 ms silence within {seconds} s and precede speech at {speech} s"
            ));
        }
        failures
    }

    /// Long text without punctuation, wrapped across lines, stays one unbroken utterance:
    /// no silence from clause limits or line breaks, and no sentence split.
    #[cfg(feature = "heavy-runtime-tests")]
    fn unpunctuated_text_failures(english: bool, output: &std::path::Path) -> Vec<String> {
        let line = if english {
            "the old keeper of the lighthouse walked slowly down the winding stairs of the tower while the storm that had been gathering over the grey sea for most of the afternoon finally broke across the rocks and the harbour wall and the small fishing boats tied up beside the quay"
        } else {
            "o velho guardião do farol desceu devagar a escada em caracol da torre enquanto a tempestade que se acumulava sobre o mar cinzento durante quase toda a tarde finalmente desabou sobre as rochas e o muro do porto e os pequenos barcos de pesca amarrados ao lado do cais"
        };
        let wrapped = line.replace(" the ", "\nthe ").replace(" o ", "\no ");
        let mut failures = Vec::new();
        let (flat_samples, rate, _) = synthesize_to(line, output);
        for (name, text) in [("one line", line), ("wrapped lines", wrapped.as_str())] {
            let (samples, _, marks) = synthesize_to(text, output);
            let edge = rate as usize * 3 / 10;
            let inner = &samples[edge.min(samples.len())..samples.len().saturating_sub(edge)];
            let runs = quiet_runs(inner, rate, 64, 250);
            if !runs.is_empty() {
                failures.push(format!("{name}: internal pause {runs:?}"));
            }
            if !marks.is_empty() {
                failures.push(format!("{name}: sentence split {marks:?}"));
            }
            let ratio = samples.len() as f64 / flat_samples.len() as f64;
            if !(0.93..1.07).contains(&ratio) {
                failures.push(format!(
                    "{name}: duration ratio {ratio} to the one-line audio"
                ));
            }
        }
        failures
    }

    /// A one-node Identity graph has no `/Ceil_output_0`: it must load as it always did.
    #[cfg(feature = "heavy-runtime-tests")]
    fn assert_loads_voice_without_duration_node(config: &std::path::Path) {
        fn field(tag: u8, body: &[u8]) -> Vec<u8> {
            assert!(body.len() < 128);
            [&[tag, body.len() as u8], body].concat()
        }
        let value = |name: &[u8]| {
            let shape = field(0x12, &field(0x0a, &[0x08, 0x01]));
            let tensor = [&[0x08, 0x01][..], &shape].concat();
            [field(0x0a, name), field(0x12, &field(0x0a, &tensor))].concat()
        };
        let node = [
            field(0x0a, b"x"),
            field(0x12, b"y"),
            field(0x22, b"Identity"),
        ]
        .concat();
        let graph = [
            field(0x0a, &node),
            field(0x12, b"g"),
            field(0x5a, &value(b"x")),
            field(0x62, &value(b"y")),
        ]
        .concat();
        let model = [
            vec![0x08, 0x08],
            field(0x42, &[0x10, 0x0d]),
            field(0x3a, &graph),
        ]
        .concat();
        let directory = std::env::temp_dir().join(format!("piper-plain-{}", unique_suffix()));
        std::fs::create_dir_all(&directory).unwrap();
        let path = directory.join("plain.onnx");
        std::fs::write(&path, &model).unwrap();
        let loaded = piper_rs::Piper::new(&path, config);
        assert!(loaded.is_ok(), "{:?}", loaded.err());
        assert!(std::fs::read(&path).unwrap() == model);
        std::fs::remove_dir_all(directory).unwrap();
    }

    fn unique_suffix() -> u128 {
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap()
            .as_nanos()
    }

    #[cfg(feature = "heavy-runtime-tests")]
    fn c_error(error: &[i8]) -> String {
        let bytes: Vec<u8> = error.iter().map(|value| *value as u8).collect();
        String::from_utf8_lossy(&bytes)
            .trim_end_matches('\0')
            .to_owned()
    }
}
