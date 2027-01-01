//! Background CPU pacing for on-device synthesis.
//!
//! iOS kills a process that keeps the CPU busy in the background (`cpu usage` resource limit: more than 80% of
//! one core over 60 s). Local Piper synthesis is pure CPU, so a locked phone that synthesizes as fast as it can
//! is terminated within a minute (observed on the iPhone 16e: 48 s CPU in 50 s, process killed). While the app
//! says it is in the background, every synthesized segment books a rest that keeps the process's CPU duty cycle
//! at or below the configured percentage; in the foreground nothing changes.
//!
//! The rest is taken before the next segment starts, never before the finished one is handed over: the listener
//! may already be waiting for that audio (a 21 s silence at a chapter start on the iPhone 16e, 2027-01-01).

use std::sync::atomic::{AtomicU32, Ordering};
#[cfg(not(target_arch = "wasm32"))]
use std::sync::Mutex;
use std::time::Duration;
#[cfg(not(target_arch = "wasm32"))]
use std::time::Instant;

/// Percent of one core the process may use while backgrounded; 0 means unpaced (foreground).
static BACKGROUND_CPU_LIMIT_PERCENT: AtomicU32 = AtomicU32::new(0);

/// A single rest never exceeds this, so a stale limit cannot freeze a job.
const MAXIMUM_REST: Duration = Duration::from_secs(60);
#[cfg(not(target_arch = "wasm32"))]
const REST_SLICE: Duration = Duration::from_millis(50);

/// Sets the background CPU budget (1..=100 percent of one core) or lifts it with 0. Applies to every running job.
pub fn set_background_cpu_limit_percent(percent: u32) {
    BACKGROUND_CPU_LIMIT_PERCENT.store(percent.min(100), Ordering::Relaxed);
    #[cfg(not(target_arch = "wasm32"))]
    if percent == 0 {
        BOOKED_REST.clear();
    }
}

pub fn background_cpu_limit_percent() -> u32 {
    BACKGROUND_CPU_LIMIT_PERCENT.load(Ordering::Relaxed)
}

/// CPU time this whole process has used so far, when the platform reports it.
#[cfg(unix)]
pub fn process_cpu_time() -> Option<Duration> {
    let mut spec = libc::timespec {
        tv_sec: 0,
        tv_nsec: 0,
    };
    // SAFETY: `spec` is a valid, writable timespec for the duration of the call.
    let status = unsafe { libc::clock_gettime(libc::CLOCK_PROCESS_CPUTIME_ID, &mut spec) };
    (status == 0).then(|| Duration::new(spec.tv_sec.max(0) as u64, spec.tv_nsec.max(0) as u32))
}

#[cfg(not(unix))]
pub fn process_cpu_time() -> Option<Duration> {
    None
}

/// The rest that keeps `cpu_used / (wall_elapsed + rest)` at or below `limit_percent`.
pub fn rest_for(cpu_used: Duration, wall_elapsed: Duration, limit_percent: u32) -> Duration {
    if limit_percent == 0 {
        return Duration::ZERO;
    }
    let needed_wall = cpu_used.mul_f64(100.0 / f64::from(limit_percent.min(100)));
    needed_wall.saturating_sub(wall_elapsed).min(MAXIMUM_REST)
}

/// Browser build: there is no on-device synthesis loop to pace (and `Instant`/`sleep` are unavailable on
/// wasm32-unknown-unknown), so every operation is a no-op.
#[cfg(target_arch = "wasm32")]
pub(crate) struct DutyCycle;

#[cfg(target_arch = "wasm32")]
impl DutyCycle {
    pub(crate) fn begin_rested(_cancelled: &dyn Fn() -> bool) -> Self {
        Self
    }

    pub(crate) fn rest_if_backgrounded(&self, _cancelled: &dyn Fn() -> bool) {}
}

/// The rest that finished work booked and the next unit of work still has to take.
#[cfg(not(target_arch = "wasm32"))]
struct BookedRest(Mutex<Option<Instant>>);

/// One for the process: the budget is the whole process's CPU, whichever job spent it.
#[cfg(not(target_arch = "wasm32"))]
static BOOKED_REST: BookedRest = BookedRest::new();

#[cfg(not(target_arch = "wasm32"))]
impl BookedRest {
    const fn new() -> Self {
        Self(Mutex::new(None))
    }

    fn until(&self) -> std::sync::MutexGuard<'_, Option<Instant>> {
        self.0.lock().unwrap_or_else(|error| error.into_inner())
    }

    fn book(&self, rest: Duration) {
        if rest.is_zero() {
            return;
        }
        let end = Instant::now() + rest;
        let mut until = self.until();
        if until.is_none_or(|booked| booked < end) {
            *until = Some(end);
        }
    }

    fn clear(&self) {
        *self.until() = None;
    }

    /// Waits (in short slices) until the booked rest is over. Returns early on cancellation, and as soon as
    /// the limit is lifted (the app came back to the foreground), which also drops the rest.
    fn take(&self, limit: &dyn Fn() -> u32, cancelled: &dyn Fn() -> bool) {
        loop {
            let Some(end) = *self.until() else {
                return;
            };
            let left = end.saturating_duration_since(Instant::now());
            if left.is_zero() || limit() == 0 {
                let mut until = self.until();
                // Work that finished meanwhile may have booked a longer rest: that one stays.
                if limit() == 0 || *until == Some(end) {
                    *until = None;
                }
                if limit() == 0 || until.is_none() {
                    return;
                }
                continue;
            }
            if cancelled() {
                return;
            }
            std::thread::sleep(REST_SLICE.min(left));
        }
    }
}

/// Measures one unit of synthesis so the rest it costs can be booked.
#[cfg(not(target_arch = "wasm32"))]
pub(crate) struct DutyCycle {
    wall: Instant,
    cpu: Option<Duration>,
}

#[cfg(not(target_arch = "wasm32"))]
impl DutyCycle {
    /// Takes the rest the previous unit of work booked, then starts measuring this one.
    pub(crate) fn begin_rested(cancelled: &dyn Fn() -> bool) -> Self {
        BOOKED_REST.take(&|| background_cpu_limit_percent(), cancelled);
        Self::begin()
    }

    fn begin() -> Self {
        Self {
            wall: Instant::now(),
            cpu: process_cpu_time(),
        }
    }

    /// Books the rest this work costs when the background limit is set, without waiting: the result goes to
    /// the listener first and the next `begin_rested` takes the rest. Cancelled work books nothing.
    pub(crate) fn rest_if_backgrounded(&self, cancelled: &dyn Fn() -> bool) {
        self.book_rest(&BOOKED_REST, background_cpu_limit_percent(), cancelled);
    }

    fn book_rest(&self, booked: &BookedRest, limit: u32, cancelled: &dyn Fn() -> bool) {
        if cancelled() {
            return;
        }
        let wall = self.wall.elapsed();
        // Without a CPU clock fall back to the wall time of the work (single-threaded upper bound).
        let cpu = match (self.cpu, process_cpu_time()) {
            (Some(before), Some(after)) => after.saturating_sub(before),
            _ => wall,
        };
        booked.book(rest_for(cpu, wall, limit));
    }
}

#[cfg(all(test, not(target_arch = "wasm32")))]
mod tests {
    use super::*;
    use std::sync::atomic::AtomicBool;

    fn spin_cpu(duration: Duration) {
        let start = process_cpu_time().unwrap();
        let mut accumulator = 0u64;
        while process_cpu_time().unwrap().saturating_sub(start) < duration {
            accumulator = accumulator.wrapping_add(1);
            std::hint::black_box(accumulator);
        }
    }

    #[test]
    fn rest_keeps_the_duty_cycle_at_or_below_the_limit() {
        // 10 s of CPU in 10 s of wall time at a 50% budget needs 10 s of rest.
        assert_eq!(
            rest_for(Duration::from_secs(10), Duration::from_secs(10), 50),
            Duration::from_secs(10)
        );
        // At 80% the same work needs 2.5 s.
        assert_eq!(
            rest_for(Duration::from_secs(10), Duration::from_secs(10), 80),
            Duration::from_millis(2500)
        );
        // Work that already took long enough (idle waits inside) needs no rest.
        assert_eq!(
            rest_for(Duration::from_secs(5), Duration::from_secs(20), 50),
            Duration::ZERO
        );
        // Unlimited (foreground) never rests; a huge burst is capped.
        assert_eq!(
            rest_for(Duration::from_secs(10), Duration::from_secs(10), 0),
            Duration::ZERO
        );
        assert_eq!(
            rest_for(Duration::from_secs(1000), Duration::ZERO, 10),
            MAXIMUM_REST
        );
        // The resulting duty cycle is within the limit for a range of limits.
        for limit in [20u32, 40, 50, 60, 80] {
            let cpu = Duration::from_millis(900);
            let wall = Duration::from_millis(1000);
            let total = wall + rest_for(cpu, wall, limit);
            assert!(
                cpu.as_secs_f64() / total.as_secs_f64() <= f64::from(limit) / 100.0 + 1e-9,
                "{limit}"
            );
        }
    }

    #[test]
    fn a_backgrounded_unit_of_work_rests_so_the_cpu_share_stays_under_the_limit() {
        let cycle = DutyCycle::begin();
        spin_cpu(Duration::from_millis(200));
        // What the unit of work cost, taken just before the rest (other test threads may also be running; the
        // rest is judged against this reading, not against CPU they burn meanwhile).
        let cpu_used = process_cpu_time()
            .unwrap()
            .saturating_sub(cycle.cpu.unwrap());
        let wall_before_rest = cycle.wall.elapsed();
        let started = Instant::now();
        let booked = BookedRest::new();
        cycle.book_rest(&booked, 50, &|| false);
        booked.take(&|| 50, &|| false);
        let rested = started.elapsed();
        let expected = rest_for(cpu_used, wall_before_rest, 50);
        assert!(
            expected >= Duration::from_millis(150),
            "the unit of work was too cheap to test: {expected:?}"
        );
        assert!(
            rested + Duration::from_millis(40) >= expected,
            "rested {rested:?}, expected about {expected:?}"
        );
        let duty = cpu_used.as_secs_f64() / (wall_before_rest + rested).as_secs_f64();
        assert!(duty <= 0.56, "duty cycle {duty:.2}");
    }

    #[test]
    fn the_foreground_is_not_slowed_and_cancellation_ends_a_rest_at_once() {
        let cycle = DutyCycle::begin();
        spin_cpu(Duration::from_millis(100));
        let started = Instant::now();
        let booked = BookedRest::new();
        cycle.book_rest(&booked, 0, &|| false);
        booked.take(&|| 0, &|| false);
        assert!(
            started.elapsed() < Duration::from_millis(40),
            "foreground rested {:?}",
            started.elapsed()
        );
        let backgrounded = DutyCycle::begin();
        spin_cpu(Duration::from_millis(400));
        let started = Instant::now();
        let cancelled = AtomicBool::new(false);
        let booked = BookedRest::new();
        backgrounded.book_rest(&booked, 10, &|| cancelled.load(Ordering::Relaxed));
        cancelled.store(true, Ordering::Relaxed);
        booked.take(&|| 10, &|| cancelled.load(Ordering::Relaxed));
        assert!(
            started.elapsed() < Duration::from_millis(60),
            "cancelled rest took {:?}",
            started.elapsed()
        );
    }

    #[test]
    fn coming_back_to_the_foreground_cuts_a_rest_short() {
        let cycle = DutyCycle::begin();
        spin_cpu(Duration::from_millis(300));
        let limit = AtomicU32::new(10);
        let booked = BookedRest::new();
        let started = Instant::now();
        std::thread::scope(|scope| {
            scope.spawn(|| {
                std::thread::sleep(Duration::from_millis(120));
                limit.store(0, Ordering::Relaxed);
            });
            cycle.book_rest(&booked, limit.load(Ordering::Relaxed), &|| false);
            booked.take(&|| limit.load(Ordering::Relaxed), &|| false);
        });
        assert!(
            started.elapsed() < Duration::from_millis(400),
            "rest lasted {:?}",
            started.elapsed()
        );
        // The foreground drops the rest: nothing is left for the next segment.
        let started = Instant::now();
        booked.take(&|| 10, &|| false);
        assert!(started.elapsed() < Duration::from_millis(40));
    }

    /// Tests that set the process-wide limit hold this, so one never reads the other's value.
    static GLOBAL_LIMIT: std::sync::Mutex<()> = std::sync::Mutex::new(());

    #[test]
    fn a_backgrounded_segment_is_handed_over_before_its_rest() {
        let _global = GLOBAL_LIMIT
            .lock()
            .unwrap_or_else(|error| error.into_inner());
        set_background_cpu_limit_percent(50);
        let cycle = DutyCycle::begin();
        spin_cpu(Duration::from_millis(300));
        let started = Instant::now();
        cycle.rest_if_backgrounded(&|| false);
        let handover = started.elapsed();
        set_background_cpu_limit_percent(0);
        // The listener is waiting for this audio: the rest it cost belongs before the next segment.
        assert!(
            handover < Duration::from_millis(60),
            "the finished segment was held back for {handover:?}"
        );
    }

    #[test]
    fn the_next_segment_takes_the_rest_the_previous_one_booked() {
        let booked = BookedRest::new();
        let cycle = DutyCycle::begin();
        spin_cpu(Duration::from_millis(200));
        cycle.book_rest(&booked, 50, &|| false);
        let end = booked.until().expect("the work booked a rest");
        let owed = end.saturating_duration_since(Instant::now());
        assert!(owed >= Duration::from_millis(150), "booked only {owed:?}");
        // Time the listener spends idle between segments counts as rest.
        std::thread::sleep(Duration::from_millis(60));
        let started = Instant::now();
        booked.take(&|| 50, &|| false);
        let waited = started.elapsed();
        assert!(Instant::now() >= end, "the rest was cut short");
        assert!(waited < owed, "waited {waited:?} of {owed:?}");
        // Taken once: the segment after that starts at once.
        let started = Instant::now();
        booked.take(&|| 50, &|| false);
        assert!(started.elapsed() < Duration::from_millis(40));
        // Cancelled work books nothing, and a longer rest is never shortened by a shorter one.
        cycle.book_rest(&booked, 50, &|| true);
        assert!(booked.until().is_none());
        booked.book(Duration::from_secs(30));
        booked.book(Duration::from_secs(1));
        let left = booked
            .until()
            .unwrap()
            .saturating_duration_since(Instant::now());
        assert!(left > Duration::from_secs(20), "{left:?}");
    }

    #[test]
    fn the_global_limit_is_clamped_and_lifted_with_zero() {
        let _global = GLOBAL_LIMIT
            .lock()
            .unwrap_or_else(|error| error.into_inner());
        set_background_cpu_limit_percent(250);
        assert_eq!(background_cpu_limit_percent(), 100);
        set_background_cpu_limit_percent(50);
        assert_eq!(background_cpu_limit_percent(), 50);
        set_background_cpu_limit_percent(0);
        assert_eq!(background_cpu_limit_percent(), 0);
    }
}
