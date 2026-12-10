//! Streaming seeks hold background work, across every job of the process, until their first
//! segment is published.
use std::sync::atomic::{AtomicUsize, Ordering};

/// Streaming seeks waiting for the first segment of their target, across every job of the process.
static FOREGROUND_SEEKS: AtomicUsize = AtomicUsize::new(0);

/// Longest a background job waits for a streaming seek (a stale hold can never freeze it).
pub(crate) const FOREGROUND_MAX_WAIT: std::time::Duration = std::time::Duration::from_secs(30);

/// Counts one streaming seek as outstanding while it is alive.
pub(super) struct ForegroundHold;
impl ForegroundHold {
    pub(super) fn new() -> Self {
        FOREGROUND_SEEKS.fetch_add(1, Ordering::AcqRel);
        Self
    }
}
impl Drop for ForegroundHold {
    fn drop(&mut self) {
        FOREGROUND_SEEKS.fetch_sub(1, Ordering::AcqRel);
    }
}

/// A streaming playback request holds background work from its start until its first segment has
/// been published (dropped then, or when the request ends). Independent of any control, so every
/// client's seek (a new request from a text position, or a chapter change) is served first.
pub(crate) struct StreamingRequestHold(#[allow(dead_code)] ForegroundHold);

pub(crate) fn hold_foreground() -> StreamingRequestHold {
    StreamingRequestHold(ForegroundHold::new())
}

/// Background work (jobs that are not streaming playback) rests while a streaming seek has
/// not produced its first segment yet, so the CPU and the TTS session go to the listener.
/// Cancellation and `max` bound the wait; the browser build has no blocking sleep and skips it.
pub(crate) fn wait_for_foreground(
    streaming: bool,
    cancelled: &dyn Fn() -> bool,
    max: std::time::Duration,
) {
    #[cfg(not(target_arch = "wasm32"))]
    {
        let started = std::time::Instant::now();
        while !streaming
            && FOREGROUND_SEEKS.load(Ordering::Acquire) > 0
            && !cancelled()
            && started.elapsed() < max
        {
            std::thread::sleep(std::time::Duration::from_millis(20));
        }
    }
    #[cfg(target_arch = "wasm32")]
    let _ = (streaming, cancelled, max);
}
