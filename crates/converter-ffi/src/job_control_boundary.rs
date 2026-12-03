use super::*;

#[no_mangle]
pub unsafe extern "C" fn converter_job_control_listening_generation_v2(
    control: *const ConverterJobControl,
) -> u64 {
    ffi_guard(
        "converter_job_control_listening_generation_v2",
        u64::MAX,
        || {
            control
                .as_ref()
                .and_then(|control| control.control.listening_plan())
                .map_or(u64::MAX, |plan| plan.generation)
        },
    )
}

/// Versioned, Unicode text-position intent. The Rust scheduler owns prefetch.
#[no_mangle]
pub unsafe extern "C" fn converter_job_control_set_listening_position_json_v2(
    control: *const ConverterJobControl,
    position_json: *const c_char,
) -> bool {
    ffi_guard(
        "converter_job_control_set_listening_position_json_v2",
        false,
        || {
            clear_last_error();
            let Some(control) = control.as_ref() else {
                return fail("Invalid null job control".into());
            };
            let result = c_string(position_json, "listening position")
                .and_then(|json| {
                    serde_json::from_str::<converter_core::tts_session::ListeningPosition>(&json)
                        .map_err(|error| error.to_string())
                })
                .and_then(|position| control.control.set_listening_position(position));
            match result {
                Ok(()) => true,
                Err(error) => fail(error),
            }
        },
    )
}

#[no_mangle]
pub unsafe extern "C" fn converter_job_control_playback_feedback_json_v2(
    control: *const ConverterJobControl,
    feedback_json: *const c_char,
) -> bool {
    ffi_guard(
        "converter_job_control_playback_feedback_json_v2",
        false,
        || {
            clear_last_error();
            let Some(control) = control.as_ref() else {
                return fail("Invalid null job control".into());
            };
            let result = c_string(feedback_json, "playback feedback")
                .and_then(|json| {
                    serde_json::from_str::<converter_core::tts_session::PlaybackFeedback>(&json)
                        .map_err(|error| error.to_string())
                })
                .and_then(|feedback| control.control.playback_feedback(&feedback));
            match result {
                Ok(()) => true,
                Err(error) => fail(error),
            }
        },
    )
}

/// Generation-bound timing observations update the portable prefetch estimate.
#[no_mangle]
pub unsafe extern "C" fn converter_job_control_observe_generation_v2(
    control: *const ConverterJobControl,
    generation: u64,
    seconds: f64,
    chars: usize,
) -> bool {
    ffi_guard("converter_job_control_observe_generation_v2", false, || {
        let Some(control) = control.as_ref() else {
            return false;
        };
        control
            .control
            .observe_generation_at(Some(generation), seconds, chars)
    })
}

#[no_mangle]
pub extern "C" fn converter_job_control_create() -> *mut ConverterJobControl {
    ffi_guard("converter_job_control_create", std::ptr::null_mut(), || {
        clear_last_error();
        Box::into_raw(Box::new(ConverterJobControl {
            control: ConversionControl::new(),
            audio_chunks: Default::default(),
            audio_space: Default::default(),
        }))
    })
}

/// Enable bounded file-backed audio events before starting conversion. Keep the
/// handle alive until the worker has finished and all queued events are drained.
#[no_mangle]
pub unsafe extern "C" fn converter_job_control_enable_audio_chunks(
    control: *const ConverterJobControl,
) -> bool {
    ffi_guard("converter_job_control_enable_audio_chunks", false, || {
        let Some(control) = control.as_ref() else {
            return false;
        };
        let Ok(mut queue) = control.audio_chunks.lock() else {
            return false;
        };
        if queue.enabled {
            return false;
        }
        queue.enabled = true;
        true
    })
}

/// Nonblocking poll. Returns an owned JSON string, or null when no event is ready.
/// Payload is {chapterIndex,chunkIndex,path}; a publication failure returns {error} and
/// cancels conversion. A full queue blocks the producer until polling frees room. Release each string with converter_string_free.
#[no_mangle]
pub unsafe extern "C" fn converter_job_control_take_audio_chunk_json(
    control: *const ConverterJobControl,
) -> *mut c_char {
    ffi_guard(
        "converter_job_control_take_audio_chunk_json",
        std::ptr::null_mut(),
        || {
            let Some(control) = control.as_ref() else {
                return ptr::null_mut();
            };
            let Ok(mut queue) = control.audio_chunks.try_lock() else {
                return ptr::null_mut();
            };
            // Retire queued bytes on cancellation, retaining the one-shot overflow error.
            if control.control.cancellation_token().is_cancelled() {
                queue.events.clear();
            }
            let event = queue
                .error
                .take()
                .map(|error| json!({"error":error}))
                .or_else(|| {
                    while let Some(event) = queue.events.pop_front() {
                        if event["version"] == 2 {
                            let generation = event["generation"].as_u64();
                            if !control.control.generation_is_current(generation) {
                                continue;
                            }
                        }
                        return Some(event);
                    }
                    None
                });
            // Room was freed (or the queue was retired): wake a blocked producer.
            control.audio_space.notify_all();
            event
                .and_then(|event| CString::new(event.to_string()).ok())
                .map_or(ptr::null_mut(), CString::into_raw)
        },
    )
}

#[no_mangle]
pub unsafe extern "C" fn converter_job_control_free(control: *mut ConverterJobControl) {
    ffi_guard("converter_job_control_free", (), || {
        if !control.is_null() {
            drop(Box::from_raw(control));
        }
    })
}

#[no_mangle]
pub unsafe extern "C" fn converter_job_control_cancel(control: *const ConverterJobControl) {
    ffi_guard("converter_job_control_cancel", (), || {
        if let Some(control) = control.as_ref() {
            control.control.cancel();
        }
    })
}

/// Updates the bounded chapter window used by playback and chunk delivery.
#[no_mangle]
pub unsafe extern "C" fn converter_job_control_set_playback_window(
    control: *const ConverterJobControl,
    current_chapter: usize,
    chapters_ahead: usize,
) {
    ffi_guard("converter_job_control_set_playback_window", (), || {
        if let Some(control) = control.as_ref() {
            control
                .control
                .set_playback_window(current_chapter, chapters_ahead);
        }
    })
}

/// Returns whether a source chapter still belongs to the active playback
/// window. Streaming adapters use this at chunk delivery so seeks can stop an
/// in-flight, now-distant chapter before its audio is persisted.
#[no_mangle]
pub unsafe extern "C" fn converter_job_control_chapter_is_in_playback_window(
    control: *const ConverterJobControl,
    chapter_index: usize,
) -> bool {
    ffi_guard(
        "converter_job_control_chapter_is_in_playback_window",
        false,
        || {
            control
                .as_ref()
                .is_some_and(|control| control.control.chapter_is_in_playback_window(chapter_index))
        },
    )
}

/// Returns whether a streaming navigation (`converter_job_control_prioritize` while streaming)
/// wants another chapter to run before `chapter_index` continues. A chapter that returns true
/// yields at its next segment boundary and is resumed later; adapters stop delivering its
/// in-flight chunks. Additive: older clients never call it.
#[no_mangle]
pub unsafe extern "C" fn converter_job_control_chapter_is_preempted(
    control: *const ConverterJobControl,
    chapter_index: usize,
) -> bool {
    ffi_guard("converter_job_control_chapter_is_preempted", false, || {
        control
            .as_ref()
            .is_some_and(|control| control.control.preempts(chapter_index))
    })
}

/// Makes `chapter_index` the next synthesis boundary. While streaming (a listening position or a
/// playback window is set) and the chapter is eligible, it also preempts the chapter in progress
/// and rests background jobs until its first segment has been delivered.
#[no_mangle]
pub unsafe extern "C" fn converter_job_control_prioritize(
    control: *const ConverterJobControl,
    chapter_index: usize,
) -> bool {
    ffi_guard("converter_job_control_prioritize", false, || {
        clear_last_error();
        let Some(control) = control.as_ref() else {
            fail::<()>("invalid null job control".to_owned());
            return false;
        };
        match control.control.prioritize(chapter_index) {
            Ok(()) => true,
            Err(error) => {
                fail::<()>(error.to_string());
                false
            }
        }
    })
}
