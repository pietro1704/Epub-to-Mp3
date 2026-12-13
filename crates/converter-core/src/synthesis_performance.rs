//! The one synthesis performance profile every client uses.
//!
//! Listening (streaming) and user-started conversion always run at full speed, with every engine
//! and on every client (Apple, Flutter, web, CLI and the HTTP server): there is no per-client or
//! per-job switch, no foreground pacing and no lowered thread priority. Rust owns the choice and
//! applies it at its own synthesis entry points; clients only call Rust.
//!
//! Background pacing while an app is backgrounded or its screen is locked is a separate,
//! client-signalled policy (`worker::background_pacing`) and is not part of this profile.

use std::sync::OnceLock;

/// How many threads ONNX Runtime's intra-op pool uses for one Piper inference.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum OnnxIntraOpThreads {
    /// Every physical core: ONNX Runtime's own default (`intra_op_num_threads = 0`).
    AllPhysicalCores,
    /// Only the performance cores of a big.LITTLE chip (A18: 2 of 6), so a synchronized op never
    /// waits for an efficiency-core straggler.
    PerformanceCores(usize),
}

impl OnnxIntraOpThreads {
    /// The explicit pool size to request, or `None` to keep the runtime default.
    pub fn explicit_count(self) -> Option<usize> {
        match self {
            Self::AllPhysicalCores => None,
            Self::PerformanceCores(count) => Some(count),
        }
    }
}

/// Scheduling class of the threads that synthesize.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub enum SynthesisThreadPriority {
    /// Apple QoS user-initiated (never lowered from a higher class); the platform's normal
    /// priority elsewhere, which Rust never lowers.
    UserInitiated,
}

/// Core counts the profile is chosen from.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct CoreTopology {
    pub physical_cores: usize,
    /// Performance cores when the platform reports a performance/efficiency split.
    pub performance_cores: Option<usize>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct SynthesisPerformanceProfile {
    pub onnx_intra_op_threads: OnnxIntraOpThreads,
    pub thread_priority: SynthesisThreadPriority,
}

impl SynthesisPerformanceProfile {
    /// Full performance for this core layout: performance cores on big.LITTLE, every physical
    /// core otherwise, always at user-initiated priority.
    pub fn for_topology(topology: CoreTopology) -> Self {
        let onnx_intra_op_threads = match topology.performance_cores {
            Some(performance) if performance >= 1 && performance < topology.physical_cores => {
                OnnxIntraOpThreads::PerformanceCores(performance)
            }
            _ => OnnxIntraOpThreads::AllPhysicalCores,
        };
        Self {
            onnx_intra_op_threads,
            thread_priority: SynthesisThreadPriority::UserInitiated,
        }
    }

    /// The profile of this host, detected once per process.
    pub fn current() -> Self {
        static CURRENT: OnceLock<SynthesisPerformanceProfile> = OnceLock::new();
        *CURRENT.get_or_init(|| Self::for_topology(host_topology()))
    }
}

/// ONNX Runtime Web threads for the browser Piper worker. Wasm threads need cross-origin
/// isolation (`SharedArrayBuffer`); without it the runtime can only use one thread.
pub fn browser_onnx_threads(hardware_concurrency: u32, cross_origin_isolated: bool) -> u32 {
    if cross_origin_isolated {
        hardware_concurrency.max(1)
    } else {
        1
    }
}

/// Raises the calling thread to the profile's priority. Called by every Rust synthesis entry point
/// and by each ONNX Runtime pool thread: threads Rust or ONNX Runtime create start at Apple's
/// `QOS_CLASS_DEFAULT`, below the client's user-initiated queue. Never lowers a higher class.
pub fn apply_to_current_thread() {
    #[cfg(target_vendor = "apple")]
    apple::raise_current_thread_qos();
}

/// The QoS class to switch to from `current`, or `None` when it is already high enough.
pub fn raised_apple_qos(current: u32) -> Option<u32> {
    (current < apple_qos::USER_INITIATED).then_some(apple_qos::USER_INITIATED)
}

/// Darwin `qos_class_t` values (`sys/qos.h`).
pub mod apple_qos {
    pub const USER_INTERACTIVE: u32 = 0x21;
    pub const USER_INITIATED: u32 = 0x19;
    pub const DEFAULT: u32 = 0x15;
    pub const UTILITY: u32 = 0x11;
    pub const BACKGROUND: u32 = 0x09;
    pub const UNSPECIFIED: u32 = 0x00;
}

#[cfg(target_vendor = "apple")]
mod apple {
    extern "C" {
        fn pthread_get_qos_class_np(
            thread: libc::pthread_t,
            class: *mut u32,
            relative_priority: *mut libc::c_int,
        ) -> libc::c_int;
        fn pthread_set_qos_class_self_np(class: u32, relative_priority: libc::c_int)
            -> libc::c_int;
    }

    pub(super) fn current_thread_qos() -> Option<u32> {
        let mut class = 0u32;
        let mut relative = 0;
        // SAFETY: both out-pointers are valid for the call; the thread is the caller's own.
        let status =
            unsafe { pthread_get_qos_class_np(libc::pthread_self(), &mut class, &mut relative) };
        (status == 0).then_some(class)
    }

    pub(super) fn raise_current_thread_qos() {
        let Some(current) = current_thread_qos() else {
            return;
        };
        if let Some(raised) = super::raised_apple_qos(current) {
            // SAFETY: sets the caller's own QoS to a valid class; a refusal keeps the old class.
            let _ = unsafe { pthread_set_qos_class_self_np(raised, 0) };
        }
    }

    pub(super) fn sysctl_count(name: &str) -> Option<usize> {
        let name = std::ffi::CString::new(name).ok()?;
        let mut value: i32 = 0;
        let mut length = std::mem::size_of::<i32>();
        // SAFETY: `value`/`length` describe a valid i32 buffer; no new value is set.
        let status = unsafe {
            libc::sysctlbyname(
                name.as_ptr(),
                (&mut value as *mut i32).cast(),
                &mut length,
                std::ptr::null_mut(),
                0,
            )
        };
        (status == 0 && value > 0).then_some(value as usize)
    }
}

/// Performance cores from per-core relative capacities (Linux `cpu_capacity`): the cores at half
/// the strongest core's capacity or more. `None` when no core is that weak, so uniform chips keep
/// every core. Android phones and tablets pair efficiency cores at about a third of the prime core.
pub fn performance_cores_from_capacities(capacities: &[u32]) -> Option<usize> {
    let strongest = capacities.iter().copied().max()?;
    let performance = capacities
        .iter()
        .filter(|capacity| u64::from(**capacity) * 2 >= u64::from(strongest))
        .count();
    (performance >= 1 && performance < capacities.len()).then_some(performance)
}

#[cfg(any(target_os = "android", target_os = "linux"))]
fn linux_core_capacities() -> Vec<u32> {
    let mut capacities = Vec::new();
    for index in 0.. {
        let path = format!("/sys/devices/system/cpu/cpu{index}/cpu_capacity");
        match std::fs::read_to_string(&path) {
            Ok(text) => match text.trim().parse() {
                Ok(capacity) => capacities.push(capacity),
                Err(_) => return Vec::new(),
            },
            Err(_) => break,
        }
    }
    capacities
}

fn host_topology() -> CoreTopology {
    #[cfg(target_vendor = "apple")]
    {
        let physical_cores = apple::sysctl_count("hw.physicalcpu")
            .or_else(|| std::thread::available_parallelism().ok().map(usize::from))
            .unwrap_or(1);
        CoreTopology {
            physical_cores,
            performance_cores: apple::sysctl_count("hw.perflevel0.physicalcpu"),
        }
    }
    #[cfg(not(target_vendor = "apple"))]
    {
        #[cfg(any(target_os = "android", target_os = "linux"))]
        let performance_cores = performance_cores_from_capacities(&linux_core_capacities());
        #[cfg(not(any(target_os = "android", target_os = "linux")))]
        let performance_cores = None;
        CoreTopology {
            physical_cores: std::thread::available_parallelism().map_or(1, usize::from),
            performance_cores,
        }
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn big_little_chips_use_the_performance_cores_at_user_initiated_priority() {
        let profile = SynthesisPerformanceProfile::for_topology(CoreTopology {
            physical_cores: 6,
            performance_cores: Some(2),
        });
        assert_eq!(
            profile.onnx_intra_op_threads,
            OnnxIntraOpThreads::PerformanceCores(2)
        );
        assert_eq!(profile.onnx_intra_op_threads.explicit_count(), Some(2));
        assert_eq!(
            profile.thread_priority,
            SynthesisThreadPriority::UserInitiated
        );
    }

    #[test]
    fn uniform_or_unknown_cores_use_every_physical_core() {
        for performance_cores in [None, Some(8), Some(0)] {
            let profile = SynthesisPerformanceProfile::for_topology(CoreTopology {
                physical_cores: 8,
                performance_cores,
            });
            assert_eq!(
                profile.onnx_intra_op_threads,
                OnnxIntraOpThreads::AllPhysicalCores,
                "{performance_cores:?}"
            );
            assert_eq!(profile.onnx_intra_op_threads.explicit_count(), None);
        }
    }

    #[test]
    fn android_efficiency_cores_are_left_out_of_the_pool() {
        // Galaxy Tab S10 FE (SM-X620): 4 A520 at 358, 3 A720 at 914, 1 prime at 1024.
        let capacities = [358, 358, 358, 358, 914, 914, 914, 1024];
        assert_eq!(performance_cores_from_capacities(&capacities), Some(4));
        let profile = SynthesisPerformanceProfile::for_topology(CoreTopology {
            physical_cores: 8,
            performance_cores: performance_cores_from_capacities(&capacities),
        });
        assert_eq!(profile.onnx_intra_op_threads.explicit_count(), Some(4));
    }

    #[test]
    fn uniform_or_missing_capacities_report_no_split() {
        assert_eq!(performance_cores_from_capacities(&[]), None);
        assert_eq!(performance_cores_from_capacities(&[1024; 8]), None);
        assert_eq!(
            performance_cores_from_capacities(&[1024, 900, 1024, 980]),
            None
        );
    }

    #[test]
    fn this_host_never_gets_a_reduced_profile() {
        let profile = SynthesisPerformanceProfile::current();
        assert_eq!(
            profile.thread_priority,
            SynthesisThreadPriority::UserInitiated
        );
        if let OnnxIntraOpThreads::PerformanceCores(count) = profile.onnx_intra_op_threads {
            assert!(count >= 1);
        }
    }

    #[test]
    fn apple_threads_below_user_initiated_are_raised_and_higher_ones_kept() {
        for lower in [
            apple_qos::UNSPECIFIED,
            apple_qos::BACKGROUND,
            apple_qos::UTILITY,
            apple_qos::DEFAULT,
        ] {
            assert_eq!(raised_apple_qos(lower), Some(apple_qos::USER_INITIATED));
        }
        assert_eq!(raised_apple_qos(apple_qos::USER_INITIATED), None);
        assert_eq!(raised_apple_qos(apple_qos::USER_INTERACTIVE), None);
    }

    #[test]
    fn browser_threads_follow_cross_origin_isolation() {
        assert_eq!(browser_onnx_threads(8, true), 8);
        assert_eq!(browser_onnx_threads(0, true), 1);
        assert_eq!(browser_onnx_threads(8, false), 1);
    }

    #[cfg(target_vendor = "apple")]
    #[test]
    fn a_new_rust_thread_is_raised_to_user_initiated() {
        let qos = std::thread::spawn(|| {
            apply_to_current_thread();
            apple::current_thread_qos()
        })
        .join()
        .unwrap();
        assert_eq!(qos, Some(apple_qos::USER_INITIATED));
    }
}
