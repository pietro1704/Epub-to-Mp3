//! Streaming seeks hold background work, across every job of the process, until their first
//! segment is published.
use std::sync::Mutex;
use std::time::Instant;

/// Streaming seeks waiting for the first segment of their target, across every job of the process.
/// Each hold is stamped with its creation time, so a stale one stops counting after `max`.
static FOREGROUND_SEEKS: Mutex<Vec<(u64, Instant)>> = Mutex::new(Vec::new());
static NEXT_HOLD_ID: std::sync::atomic::AtomicU64 = std::sync::atomic::AtomicU64::new(0);

fn seeks() -> std::sync::MutexGuard<'static, Vec<(u64, Instant)>> {
    FOREGROUND_SEEKS.lock().unwrap_or_else(|e| e.into_inner())
}

/// Longest a background job waits for a streaming seek (a stale hold can never freeze it).
pub(crate) const FOREGROUND_MAX_WAIT: std::time::Duration = std::time::Duration::from_secs(30);

/// Counts one streaming seek as outstanding while it is alive.
pub(super) struct ForegroundHold(u64);
impl ForegroundHold {
    pub(super) fn new() -> Self {
        let id = NEXT_HOLD_ID.fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        seeks().push((id, Instant::now()));
        Self(id)
    }
}
impl Drop for ForegroundHold {
    fn drop(&mut self) {
        seeks().retain(|(id, _)| *id != self.0);
    }
}

/// Whether a hold younger than `max` is outstanding.
fn fresh_hold(max: std::time::Duration) -> bool {
    seeks().iter().any(|(_, created)| created.elapsed() < max)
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
        let started = Instant::now();
        // `max` is the age limit of a hold, not a per-call budget: a stale hold cannot cost every
        // segment of a job its own wait.
        while !streaming && !cancelled() && fresh_hold(max) {
            std::thread::sleep(std::time::Duration::from_millis(20));
        }
        if started.elapsed() > std::time::Duration::from_secs(1) {
            crate::diagnostic!(
                "background job waited {} ms for a listening seek",
                started.elapsed().as_millis()
            );
        }
    }
    #[cfg(target_arch = "wasm32")]
    let _ = (streaming, cancelled, max);
}
