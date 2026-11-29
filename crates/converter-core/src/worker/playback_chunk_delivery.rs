use super::VersionedStreamingChunkSink;
use crate::conversion_control::ConversionControl;
use std::sync::atomic::Ordering;

pub(super) fn dispatch_playback_chunk_at_generation(
    control: Option<&ConversionControl>,
    sink: Option<&VersionedStreamingChunkSink>,
    chapter_index: usize,
    chunk_index: usize,
    bytes: &[u8],
    stale_window_cancelled: &std::sync::atomic::AtomicBool,
    generation: Option<u64>,
) -> bool {
    let replaced = || control.is_some_and(|control| !control.generation_is_current(generation));
    if control.is_some_and(|control| !control.chapter_is_in_playback_window(chapter_index)) {
        stale_window_cancelled.store(true, Ordering::Release);
        return false;
    }
    if replaced() {
        stale_window_cancelled.store(true, Ordering::Release);
        return false;
    }
    let bytes = crate::audio::strip_duration_header(bytes);
    let accepted = sink.is_none_or(|sink| sink(chapter_index, chunk_index, &bytes, generation));
    if replaced() {
        stale_window_cancelled.store(true, Ordering::Release);
        return false;
    }
    accepted
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::sync::{atomic::AtomicBool, Arc, Mutex};

    const AUDIO: &[u8] = include_bytes!("../../../../tests/fixtures/audio/mono-24000-48k-info.mp3");

    /// Android's ExoPlayer ends the stream after the frames a chunk's own Info header declares
    /// (the A8 "stuck in state=2" defect), so a published chunk must not carry one.
    #[test]
    fn a_published_chunk_has_no_duration_header() {
        let seen = Arc::new(Mutex::new(Vec::new()));
        let record = seen.clone();
        let sink: VersionedStreamingChunkSink = Arc::new(move |_, _, bytes, _| {
            *record.lock().unwrap() = bytes.to_vec();
            true
        });
        assert!(dispatch_playback_chunk_at_generation(
            None,
            Some(&sink),
            0,
            0,
            AUDIO,
            &AtomicBool::new(false),
            None,
        ));
        let delivered = seen.lock().unwrap().clone();
        assert!(delivered.len() < AUDIO.len());
        assert!(!delivered.windows(4).any(|w| w == b"Info" || w == b"Xing"));
    }
}
