use super::*;

pub(super) unsafe fn convert_job_json(
    handle: *const ConverterSession,
    output_dir: *const c_char,
    job_id: *const c_char,
    chapter_start: i32,
    chapter_end: i32,
    progress_callback: ConverterProgressCallback,
    callback: ConverterChapterCompletedCallback,
    context: *mut c_void,
    control: Option<ConversionControl>,
    chunk_callback: ConverterAudioChunkCallback,
    options: EmbeddedConversionOptionsV1,
) -> *mut c_char {
    clear_last_error();
    let _ = rustls::crypto::ring::default_provider().install_default();
    let session = match handle.as_ref() {
        Some(handle) => handle,
        None => return fail("invalid null session handle".to_owned()),
    };
    let output_dir = match c_string(output_dir, "output directory") {
        Ok(value) => Path::new(&value).to_path_buf(),
        Err(error) => return fail(error),
    };
    let job_id = match c_string(job_id, "job ID") {
        Ok(value) if !value.is_empty() => value,
        Ok(_) => return fail("job ID must not be empty".to_owned()),
        Err(error) => return fail(error),
    };
    let Some(output_parent) = output_dir.parent() else {
        return fail("output directory must have a parent".to_owned());
    };
    if output_dir.file_name().and_then(|name| name.to_str()) != Some(job_id.as_str()) {
        return fail("output directory name must match the job ID".to_owned());
    }
    if let Err(error) = std::fs::create_dir_all(&output_dir) {
        return fail(format!("failed to create output directory: {error}"));
    }
    let output_root = output_parent.to_string_lossy().into_owned();
    let mut config = AppConfig::from_paths(resolve_paths_from(
        [("OUTPUT_DIR".to_owned(), output_root.clone())],
        output_parent.to_path_buf(),
    ));
    config.max_parallel = config.max_parallel.min(embedded_chapter_parallelism_cap());
    if let Err(error) = options.validate_contract() {
        return fail(error);
    }
    let selection = match options.selection_input().resolve(
        &config.paths.piper_models_dir,
        session.platform_tts.is_some(),
    ) {
        Ok(selection) => selection,
        Err(error) => return fail(error),
    };
    if selection.piper_model.is_some() {
        #[cfg(feature = "piper-runtime")]
        if let Some(directory) = options.espeak_data_directory.as_deref() {
            if let Err(error) = piper_runtime::set_espeak_data_directory(Path::new(directory)) {
                if !selection.preferences.continues_native() {
                    return fail(error);
                }
            }
        }
        #[cfg(feature = "piper-runtime")]
        piper_runtime_register_embedded();
        #[cfg(not(feature = "piper-runtime"))]
        piper_runtime_register_unavailable();
    }
    let execution_options = options.execution_options();
    let queued_audio = options.audio_chunks.clone();
    let audio_space = options.audio_space.clone().unwrap_or_default();
    let pronunciation = options.pronunciation.clone();
    let language_overrides = options.language_overrides.clone();
    let control = if let Some(predecessor) = options.recovery_job_id.as_deref() {
        let recovery_control = control.unwrap_or_default();
        if let Err(error) = recovery_control.set_recovery_job(predecessor) {
            return fail(error.to_string());
        }
        Some(recovery_control)
    } else {
        control
    };
    let request = converter_core::worker::ConversionRequest {
        chapter_per_file: session.session.chapter_per_file(),
        tts_preferences: Some(selection.preferences.clone()),
        models_root: selection.models_root,
        input: session.session.input_path().to_path_buf(),
        job_id: job_id.clone(),
        engine: Some(selection.preferences.primary.engine.clone()),
        voice: selection.preferences.primary.voice.clone(),
        language: options.language,
        piper_model: selection.piper_model,
        piper_config: selection.piper_config,
        chapter_indices: positional_chapter_selection(session, chapter_start, chapter_end),
        no_parallel: chapter_start >= 0 || control.is_some(),
    };
    let progress_log = output_dir.join("conversion.log");
    let chapter_log = progress_log.clone();
    let progress_log_file = std::sync::Mutex::new(None::<std::fs::File>);
    let system_voice_used = Arc::new(std::sync::atomic::AtomicBool::new(false));
    let used_system = Arc::clone(&system_voice_used);
    let context_address = context as usize;
    let progress_callback = progress_callback;
    let conversion_started = std::time::Instant::now();
    let previous_event = std::sync::Mutex::new(conversion_started);
    let worker = match converter_core::worker::ConversionWorker::new(config) {
        Ok(worker) => worker,
        Err(error) => return fail_worker(&error),
    }
    .with_progress(Arc::new(move |event| {
        if event.engine.as_deref() == Some("system") {
            used_system.store(true, std::sync::atomic::Ordering::Release);
        }
        use std::io::Write;
        let line = progress_log_line(&event, conversion_started, &previous_event);
        // One append handle per job instead of an open and close per event.
        let mut log = progress_log_file
            .lock()
            .unwrap_or_else(|poison| poison.into_inner());
        if log.is_none() {
            *log = std::fs::OpenOptions::new()
                .create(true)
                .append(true)
                .open(&progress_log)
                .ok();
        }
        if let Some(file) = log.as_mut() {
            let _ = file.write_all(line.as_bytes());
        }
        if let Some(callback) = progress_callback {
            if let Ok(json) = serde_json::to_string(&event) {
                if let Ok(json) = CString::new(json) {
                    unsafe { callback(json.as_ptr(), context_address as *mut c_void) };
                }
            }
        }
    }))
    .with_chapter_completed(Arc::new(move |event| {
        // Log readers (Android and desktop Flutter) learn which chapters are playable from this line.
        use std::io::Write;
        if let Ok(mut file) = std::fs::OpenOptions::new()
            .create(true)
            .append(true)
            .open(&chapter_log)
        {
            let _ = file.write_all(chapter_completed_log_line(&event).as_bytes());
        }
        let Some(callback) = callback else { return };
        let Ok(json) = serde_json::to_string(&event) else {
            return;
        };
        let Ok(json) = CString::new(json) else { return };
        unsafe { callback(json.as_ptr(), context_address as *mut c_void) };
    }));
    let worker = worker
        .with_execution_options(execution_options)
        .with_tts_policy_state(options.tts_policy_state.clone().unwrap_or_default())
        // The session's parse serves the conversion while the source file is unchanged.
        .with_book_source(session.session.book_source());
    let chunk_context_address = context as usize;
    let worker = if let Some(provider) = session.platform_tts.clone() {
        worker.with_platform_tts(provider)
    } else {
        worker
    };
    let queue_control = control.clone();
    let queue_root = output_dir.join(".streaming").join(format!(
        "run-{}-{}",
        std::process::id(),
        std::time::SystemTime::now()
            .duration_since(std::time::UNIX_EPOCH)
            .unwrap_or_default()
            .as_nanos()
    ));
    let worker = if let Some(queue) =
        queued_audio.filter(|queue| queue.lock().is_ok_and(|queue| queue.enabled))
    {
        worker.with_versioned_streaming_chunks(Arc::new(move |chapter_index, chunk_index, audio, generation| {
            if queue_control
                .as_ref()
                .is_some_and(|control| control.cancellation_token().is_cancelled())
            {
                return false;
            }
            let generation_root = queue_root.join(format!("generation-{}", generation.unwrap_or(0)));
            let path = generation_root.join(format!("chapter-{chapter_index}-chunk-{chunk_index}.mp3"));
            let failure = publish_streaming_chunk(&generation_root, &path, audio).err();
            let Ok(mut queue) = queue.lock() else {
                return false;
            };
            if let Some(error) = failure {
                queue.error = Some(format!("Streaming audio publication failed: {error}"));
                if let Some(control) = queue_control.as_ref() {
                    control.cancel();
                }
                return false;
            }
            if queue_control
                .as_ref()
                .is_some_and(|control| control.cancellation_token().is_cancelled())
            {
                let _ = std::fs::remove_file(&path);
                return false;
            }
            // Backpressure: a consumer slower than synthesis (for example a burst of
            // cached segments) holds the producer here instead of failing the job.
            while queue.events.len() >= AUDIO_CHUNK_QUEUE_CAPACITY {
                queue = match audio_space.wait_timeout(queue, std::time::Duration::from_millis(50)) {
                    Ok((queue, _)) => queue,
                    Err(_) => return false,
                };
                if queue_control
                    .as_ref()
                    .is_some_and(|control| control.cancellation_token().is_cancelled())
                {
                    let _ = std::fs::remove_file(&path);
                    return false;
                }
            }
            queue.events.push_back(
                json!({"version":2,"generation":generation,"format":{"encoding":"mp3"},"chapterIndex":chapter_index,"chunkIndex":chunk_index,"path":path}),
            );
            true
        }))
    } else if let Some(chunk_callback) = chunk_callback {
        worker.with_streaming_chunks(Arc::new(move |chapter_index, chunk_index, audio| unsafe {
            chunk_callback(
                chapter_index,
                chunk_index,
                audio.as_ptr(),
                audio.len(),
                chunk_context_address as *mut c_void,
            )
        }))
    } else {
        worker
    };
    let worker = if let Some(control) = control {
        worker.with_control(control)
    } else {
        worker
    };
    let worker = match worker.with_pronunciation(pronunciation) {
        Ok(worker) => worker,
        Err(error) => return fail_worker(&error),
    };
    let worker = match worker.with_language_overrides(language_overrides) {
        Ok(worker) => worker,
        Err(error) => return fail_worker(&error),
    };
    let conversion_thread = match std::thread::Builder::new()
        .name("converter-ffi-conversion".into())
        .stack_size(8 * 1024 * 1024)
        .spawn(move || {
            std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| worker.run(request)))
        }) {
        Ok(thread) => thread,
        Err(error) => return fail(format!("failed to start conversion thread: {error}")),
    };
    let result = conversion_thread
        .join()
        .unwrap_or_else(|payload| Err(payload));
    match result {
        Err(payload) => {
            let message = payload
                .downcast_ref::<&str>()
                .copied()
                .or_else(|| payload.downcast_ref::<String>().map(String::as_str))
                .unwrap_or("unknown panic payload");
            fail(format!(
                "Rust converter panicked during embedded conversion: {message}"
            ))
        }
        Ok(Err(error)) => fail_worker(&error),
        Ok(Ok(manifest)) => {
            let audio_path = manifest
                .chapters
                .first()
                .map(|chapter| output_dir.join(&chapter.filename));
            let response = serde_json::json!({
                "audioPath": audio_path.map(|path| path.to_string_lossy().into_owned()),
                "manifest": manifest,
                "systemVoiceUsed": system_voice_used.load(std::sync::atomic::Ordering::Acquire),
            });
            match serde_json::to_string(&response)
                .ok()
                .and_then(|value| CString::new(value).ok())
            {
                Some(value) => value.into_raw(),
                None => fail("failed to serialize conversion manifest".to_owned()),
            }
        }
    }
}

pub(super) fn positional_chapter_selection(
    session: &ConverterSession,
    chapter_start: i32,
    chapter_end: i32,
) -> Option<Vec<String>> {
    if chapter_start < 0 {
        return None;
    }
    let start = chapter_start as usize;
    let chapter_count = session.session.chapter_count();
    let end = if chapter_end < 0 {
        chapter_count.saturating_sub(1)
    } else if chapter_end >= chapter_start {
        chapter_end as usize
    } else {
        start
    };
    Some(
        (start..=end)
            .map(|index| format!("position:{index}"))
            .collect(),
    )
}

/// Embedded Apple clients use two concurrent chapter workers by default.
/// Edge TTS is a shared remote service, so this keeps the throughput gain
/// bounded while allowing `RUST_CHAPTER_PARALLELISM=1` for serial benchmarks.
pub(super) fn embedded_chapter_parallelism_cap() -> usize {
    if cfg!(target_os = "macos") || cfg!(target_os = "ios") {
        2
    } else {
        1
    }
}

/// One `conversion.log` line per finished chapter: `[Rust] chapter-completed {json}` with the
/// `ChapterCompletionEvent` (`chapterIndex`, `audioPath`, `chapterTitle`, ...).
pub(super) fn chapter_completed_log_line(
    event: &converter_core::worker::ChapterCompletionEvent,
) -> String {
    format!(
        "[Rust] chapter-completed {}\n",
        serde_json::to_string(event).unwrap_or_default()
    )
}

#[cfg(test)]
mod chapter_log_tests {
    #[test]
    fn chapter_completed_line_carries_index_and_audio_path() {
        let event = converter_core::worker::ChapterCompletionEvent {
            job_id: "j".into(),
            book_title: "B".into(),
            book_author: "A".into(),
            chapter_index: 3,
            chapters_total: 5,
            chapters_completed: 1,
            chapter_title: "Three".into(),
            filename: "c.mp3".into(),
            audio_path: "/o/c.mp3".into(),
            text_chars: 10,
        };
        let line = super::chapter_completed_log_line(&event);
        let json = line
            .strip_prefix("[Rust] chapter-completed ")
            .unwrap()
            .trim_end();
        let value: serde_json::Value = serde_json::from_str(json).unwrap();
        assert_eq!(value["chapterIndex"], 3);
        assert_eq!(value["audioPath"], "/o/c.mp3");
        assert!(!line[..line.len() - 1].contains('\n'));
    }
}

pub(super) fn progress_log_line(
    event: &converter_core::worker::ProgressEvent,
    started: std::time::Instant,
    previous_event: &std::sync::Mutex<std::time::Instant>,
) -> String {
    let now = std::time::Instant::now();
    let since_previous = previous_event
        .lock()
        .map(|mut previous| {
            let elapsed = now.duration_since(*previous);
            *previous = now;
            elapsed
        })
        .unwrap_or_default();
    let unix_ms = std::time::SystemTime::now()
        .duration_since(std::time::UNIX_EPOCH)
        .unwrap_or_default()
        .as_millis();
    format!(
        "[Rust] unix_ms={unix_ms} elapsed_ms={} since_event_ms={} state={} chapter={:?} completed={} total={} percent={:.1} engine={:?} model_id={:?} voice={:?} cached_segments={} eta_seconds={:?} {}\n",
        started.elapsed().as_millis(),
        since_previous.as_millis(),
        event.state,
        event.chapter_index,
        event.chapters_completed,
        event.chapters_total,
        event.percent,
        event.engine,
        event.model_id.as_deref().unwrap_or_default(),
        event.voice.as_deref().unwrap_or_default(),
        event.render_progress.as_ref().map_or(0, |progress| progress.cached_segments),
        event.render_progress.as_ref().and_then(|progress| progress.eta_seconds),
        event.message
    )
}

fn publish_streaming_chunk(
    generation_root: &std::path::Path,
    path: &std::path::Path,
    audio: &[u8],
) -> Result<(), String> {
    use std::io::Write;
    std::fs::create_dir_all(generation_root).map_err(|error| error.to_string())?;
    // Every chapter/chunk pair is immutable within this conversion.
    let mut file = std::fs::OpenOptions::new()
        .create_new(true)
        .write(true)
        .open(path)
        .map_err(|error| error.to_string())?;
    file.write_all(audio).map_err(|error| error.to_string())?;
    Ok(())
}

#[cfg(test)]
mod streaming_chunk_sync_tests {
    use super::*;

    #[test]
    fn streaming_chunk_publication_does_not_sync_each_chunk() {
        let temp = tempfile::tempdir().unwrap();
        let generation_root = temp.path().join("generation-0");
        let audio = b"chunk-mp3-bytes";
        let before = converter_core::cache::sync_all_calls();
        for chunk_index in 0..5 {
            let path = generation_root.join(format!("chapter-0-chunk-{chunk_index}.mp3"));
            publish_streaming_chunk(&generation_root, &path, audio).unwrap();
            assert_eq!(std::fs::read(&path).unwrap(), audio);
        }
        let syncs = converter_core::cache::sync_all_calls() - before;
        assert_eq!(
            syncs, 0,
            "publishing 5 ephemeral streaming chunks called sync_all {syncs} times"
        );
        // Existing chunk paths remain immutable.
        let duplicate = generation_root.join("chapter-0-chunk-0.mp3");
        assert!(publish_streaming_chunk(&generation_root, &duplicate, audio).is_err());
    }
}
