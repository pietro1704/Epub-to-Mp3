use super::WorkerError;
use crate::{audio, cache};
use serde::{Deserialize, Serialize};
use std::{
    fs,
    path::{Path, PathBuf},
};

pub(super) fn cached_chapter_text(path: &Path, expected: &str) -> Result<String, WorkerError> {
    if let Ok(text) = cache::read_json::<String>(path) {
        if text == expected {
            return Ok(text);
        }
    }
    cache::atomic_write_json(path, expected)?;
    Ok(expected.to_owned())
}

pub(super) fn chapter_audio_request_key(
    source_key: &str,
    chapter_index: &str,
    text: &str,
    engine: &str,
    voice: Option<&str>,
    language: Option<&str>,
) -> Result<String, WorkerError> {
    let text_key = cache::sha256_bytes(text.as_bytes());
    let request =
        serde_json::to_vec(&(source_key, chapter_index, text_key, engine, voice, language))
            .map_err(cache::CacheError::from)?;
    Ok(cache::sha256_bytes(&request))
}

#[derive(Debug, Serialize, Deserialize)]
pub(super) struct ChapterAudioReceipt {
    pub(super) version: u8,
    pub(super) fallback_used: bool,
    #[serde(default)]
    pub(super) provider: Option<String>,
    #[serde(default)]
    pub(super) used_selections: Vec<crate::tts_preferences::TtsSelection>,
    #[serde(default)]
    pub(super) synthesis_sessions: Vec<crate::tts_session::ResolvedIdentity>,
    #[serde(default)]
    pub(super) segment_receipts: Vec<crate::tts_session::SynthesisReceipt>,
    pub(super) request_key: String,
    pub(super) audio_sha256: String,
    pub(super) size: u64,
}

pub(super) fn chapter_audio_receipt_path(output: &Path) -> PathBuf {
    output.with_extension("mp3.complete.json")
}

pub(super) fn chapter_audio_is_complete(output: &Path, request_key: &str) -> bool {
    let Ok(receipt) = cache::read_json::<ChapterAudioReceipt>(chapter_audio_receipt_path(output))
    else {
        return false;
    };
    if receipt.version != 2 || receipt.request_key != request_key || receipt.size == 0 {
        return false;
    }
    fs::metadata(output).is_ok_and(|metadata| metadata.is_file() && metadata.len() == receipt.size)
        && cache::sha256_file(output).is_ok_and(|hash| hash == receipt.audio_sha256)
}

/// A requested fallback does not invalidate healthy Piper audio. Unknown native
/// voice identities prevent reuse only when native synthesis actually occurred.
pub(super) fn chapter_audio_is_reusable(
    output: &Path,
    key: &str,
    reject_opaque_native: bool,
) -> bool {
    if !chapter_audio_is_complete(output, key) {
        return false;
    }
    if !reject_opaque_native {
        return true;
    }
    cache::read_json::<ChapterAudioReceipt>(chapter_audio_receipt_path(output)).is_ok_and(
        |receipt| {
            !receipt.used_selections.is_empty()
                && receipt.used_selections.iter().all(|s| s.engine != "system")
                && !receipt
                    .provider
                    .as_deref()
                    .is_some_and(|p| p.contains("system"))
        },
    )
}

pub(super) fn refresh_chapter_audio_receipt(output: &Path) -> Result<(), WorkerError> {
    let receipt_path = chapter_audio_receipt_path(output);
    let mut receipt: ChapterAudioReceipt = cache::read_json(&receipt_path)?;
    receipt.size = fs::metadata(output)?.len();
    receipt.audio_sha256 = cache::sha256_file(output)?;
    cache::atomic_write_json(receipt_path, &receipt)?;
    Ok(())
}

/// Whether published chapter audio still has the exact bytes its completion
/// receipt recorded when the audio was accepted. This is independent of the
/// request that produced it, so a client can audit an old job without rebuilding
/// its synthesis identity; missing audio or a missing receipt is not intact.
pub fn retained_chapter_audio_is_intact(output: &Path) -> bool {
    cache::read_json::<ChapterAudioReceipt>(chapter_audio_receipt_path(output))
        .is_ok_and(|receipt| chapter_audio_is_complete(output, &receipt.request_key))
}

/// Withdraw the completion receipt of audio that failed independent validation,
/// so the next run of its job synthesizes that chapter again. The audio itself
/// stays in place until a validated replacement is published over it.
pub(super) fn discard_chapter_audio_receipt(output: &Path) -> std::io::Result<()> {
    match fs::remove_file(chapter_audio_receipt_path(output)) {
        Err(error) if error.kind() != std::io::ErrorKind::NotFound => Err(error),
        _ => Ok(()),
    }
}

/// Repair retained audio only after validating its existing receipt. Copies in
/// the offline library may have no receipt; source jobs retain their identity.
pub fn prepare_retained_audio(output: &Path) -> Result<(), WorkerError> {
    // Export and queue mounting can request the same retained file concurrently.
    // Serialize the audio/receipt pair across those in-process callers.
    static PREPARATION: std::sync::Mutex<()> = std::sync::Mutex::new(());
    let _guard = PREPARATION
        .lock()
        .map_err(|_| WorkerError::Unsupported("Audio preparation lock poisoned".into()))?;
    if !audio::mp3_needs_finalization(output)? {
        return Ok(());
    }
    let receipt_path = chapter_audio_receipt_path(output);
    let receipt: Option<ChapterAudioReceipt> = if receipt_path.exists() {
        let receipt: ChapterAudioReceipt = cache::read_json(&receipt_path)?;
        if !chapter_audio_is_complete(output, &receipt.request_key) {
            return Err(WorkerError::Audio(audio::AudioError::Validation(
                "Retained audio receipt mismatch".into(),
            )));
        }
        Some(receipt)
    } else {
        None
    };
    if audio::finalize_mp3(output)? && receipt.is_some() {
        refresh_chapter_audio_receipt(output)?;
    }
    Ok(())
}

#[cfg(test)]
pub(super) fn ensure_chapter_audio(
    output: &Path,
    request_key: &str,
    synthesize: impl FnOnce(&Path) -> Result<(), WorkerError>,
) -> Result<(), WorkerError> {
    ensure_chapter_audio_with_options(output, request_key, false, synthesize)
}

#[cfg(test)]
pub(super) fn ensure_chapter_audio_with_options(
    output: &Path,
    request_key: &str,
    force: bool,
    synthesize: impl FnOnce(&Path) -> Result<(), WorkerError>,
) -> Result<(), WorkerError> {
    ensure_chapter_audio_with_control(output, request_key, force, None, None, None, synthesize)
}

pub(super) fn ensure_chapter_audio_with_control(
    output: &Path,
    request_key: &str,
    force: bool,
    control: Option<&crate::conversion_control::ConversionControl>,
    generation: Option<u64>,
    chapter: Option<usize>,
    synthesize: impl FnOnce(&Path) -> Result<(), WorkerError>,
) -> Result<(), WorkerError> {
    if !force && chapter_audio_is_complete(output, request_key) {
        let _lease = control
            .map(|control| control.lease_generation(generation, chapter))
            .transpose()
            .map_err(|_| WorkerError::Cancelled)?;
        prepare_retained_audio(output)?;
        return Ok(());
    }
    let parent = output
        .parent()
        .filter(|path| !path.as_os_str().is_empty())
        .unwrap_or_else(|| Path::new("."));
    fs::create_dir_all(parent)?;
    let staging = tempfile::Builder::new()
        .prefix(".chapter-audio-")
        .tempdir_in(parent)?;
    let pending = staging.path().join("chapter.mp3");
    synthesize(&pending)?;
    if force {
        audio::validate_audio(&pending, 100)?;
    }
    let metadata = fs::metadata(&pending)?;
    if !metadata.is_file() || metadata.len() == 0 {
        return Err(WorkerError::Audio(audio::AudioError::Validation(
            "synthesis produced an empty audio artifact".into(),
        )));
    }
    let usage_path = pending.with_extension("tts-usage.json");
    let (used_selections, fallback_used) = if usage_path.is_file() {
        cache::read_json::<(Vec<crate::tts_preferences::TtsSelection>, bool)>(&usage_path)?
    } else {
        (Vec::new(), false)
    };
    let receipt = ChapterAudioReceipt {
        segment_receipts: if pending.with_extension("tts-receipts.json").is_file() {
            cache::read_json(pending.with_extension("tts-receipts.json"))?
        } else {
            Vec::new()
        },
        synthesis_sessions: if pending.with_extension("tts-sessions.json").is_file() {
            cache::read_json(pending.with_extension("tts-sessions.json"))?
        } else {
            Vec::new()
        },
        used_selections,
        version: 2,
        fallback_used,
        provider: fs::read_to_string(pending.with_extension("provider")).ok(),
        request_key: request_key.to_owned(),
        audio_sha256: cache::sha256_file(&pending)?,
        size: metadata.len(),
    };
    // Only publish a successfully finished synthesis. A synthesis failure leaves
    // the previous artifact and its completion receipt intact.
    let pending_receipt = staging.path().join("complete.json");
    cache::atomic_write_json(&pending_receipt, &receipt)?;
    let _lease = control
        .map(|control| control.lease_generation(generation, chapter))
        .transpose()
        .map_err(|_| {
            if control.is_some_and(|control| control.cancellation_token().is_cancelled()) {
                WorkerError::Cancelled
            } else {
                WorkerError::PlaybackWindowChanged
            }
        })?;
    // One durable barrier for the finished, finalized chapter artifact right
    // before atomic publication (write mode required on Windows for sync_all).
    cache::sync_file(&fs::File::options().write(true).open(&pending)?)?;
    fs::rename(&pending, output)?;
    fs::rename(pending_receipt, chapter_audio_receipt_path(output))?;
    Ok(())
}

#[cfg(test)]
mod retained_audio_tests {
    use super::*;

    #[test]
    fn retained_audio_is_intact_only_while_bytes_and_receipt_agree() {
        let root = tempfile::tempdir().unwrap();
        let output = root.path().join("0001-Chapter.mp3");
        assert!(!retained_chapter_audio_is_intact(&output));
        ensure_chapter_audio(&output, "request-key", |pending| {
            fs::write(pending, b"accepted chapter audio").map_err(WorkerError::from)
        })
        .unwrap();
        assert!(retained_chapter_audio_is_intact(&output));

        fs::write(&output, b"accepted chapter audio, altered").unwrap();
        assert!(!retained_chapter_audio_is_intact(&output));
        fs::write(&output, b"accepted chapter audio").unwrap();
        assert!(retained_chapter_audio_is_intact(&output));

        discard_chapter_audio_receipt(&output).unwrap();
        assert!(!retained_chapter_audio_is_intact(&output));
        assert_eq!(fs::read(&output).unwrap(), b"accepted chapter audio");
        // Withdrawing an absent receipt is not an error.
        discard_chapter_audio_receipt(&output).unwrap();
        assert!(!chapter_audio_is_complete(&output, "request-key"));
    }
}
