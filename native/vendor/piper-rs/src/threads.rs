//! Thread settings for the ONNX session, set by the host's synthesis performance profile.
//!
//! `converter-core` owns the profile (performance cores on Apple big.LITTLE, every physical core
//! elsewhere, user-initiated priority); the host passes it here before the first session loads.
//! Without a configuration the runtime defaults apply.

use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::OnceLock;

/// 0 keeps the runtime default (every physical core).
static INTRA_OP_THREADS: AtomicUsize = AtomicUsize::new(0);
/// Runs first in every intra-op pool thread (raises its priority to the profile's).
static POOL_THREAD_SETUP: OnceLock<fn()> = OnceLock::new();

/// Sets the intra-op pool size (`None`: runtime default) and the setup each pool thread runs first.
/// Applies to sessions loaded afterwards.
pub fn configure(intra_op_threads: Option<usize>, pool_thread_setup: fn()) {
    INTRA_OP_THREADS.store(intra_op_threads.unwrap_or(0), Ordering::Release);
    let _ = POOL_THREAD_SETUP.set(pool_thread_setup);
}

/// Configured intra-op pool size, or `None` to keep the runtime default.
pub fn intra_op_threads() -> Option<usize> {
    match INTRA_OP_THREADS.load(Ordering::Acquire) {
        0 => None,
        count => Some(count),
    }
}

/// Creates the session's pool threads with the profile's setup, so they do not start at the
/// platform's default priority (Apple: `QOS_CLASS_DEFAULT`, below the caller's user-initiated).
pub(crate) struct ProfileThreads(pub(crate) fn());

impl ort::environment::ThreadManager for ProfileThreads {
    type Thread = std::thread::JoinHandle<()>;

    fn create(&self, work: impl FnOnce() + Send + 'static) -> ort::Result<Self::Thread> {
        let setup = self.0;
        std::thread::Builder::new()
            .name("piper-onnx-intra-op".into())
            .spawn(move || {
                setup();
                work();
            })
            .map_err(|error| ort::Error::new(error.to_string()))
    }

    fn join(thread: Self::Thread) -> ort::Result<()> {
        let _ = thread.join();
        Ok(())
    }
}

/// Applies the configured profile to a session builder. A refused setting keeps the runtime
/// default instead of failing the load.
pub(crate) fn apply(builder: ort::session::builder::SessionBuilder) -> ort::session::builder::SessionBuilder {
    let builder = match intra_op_threads() {
        Some(count) => builder.clone().with_intra_threads(count).unwrap_or(builder),
        None => builder,
    };
    // Only Apple starts new threads below the caller's class; elsewhere the runtime's own
    // threads already run at normal priority and keep its thread placement.
    match POOL_THREAD_SETUP.get().filter(|_| cfg!(target_vendor = "apple")) {
        Some(setup) => builder
            .clone()
            .with_thread_manager(ProfileThreads(*setup))
            .unwrap_or(builder),
        None => builder,
    }
}
