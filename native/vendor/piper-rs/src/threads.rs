//! Intra-op thread choice for the ONNX session.
//!
//! On Apple big.LITTLE chips (A18: 2 performance + 4 efficiency cores) the
//! default pool spans every core, so each synchronized op waits for the slowest
//! efficiency core. Pinning the pool to the performance cores removes that
//! straggler wait; other targets keep the runtime default.

/// Threads for the intra-op pool, or `None` to keep the runtime default.
pub(crate) fn intra_op_threads(perf_cores: Option<usize>, all_cores: usize) -> Option<usize> {
    match perf_cores {
        Some(perf) if perf >= 1 && perf < all_cores => Some(perf),
        _ => None,
    }
}

#[cfg(any(target_os = "ios", target_os = "macos"))]
fn sysctl_count(name: &str) -> Option<usize> {
    extern "C" {
        fn sysctlbyname(
            name: *const std::os::raw::c_char,
            oldp: *mut std::os::raw::c_void,
            oldlenp: *mut usize,
            newp: *mut std::os::raw::c_void,
            newlen: usize,
        ) -> std::os::raw::c_int;
    }
    let name = std::ffi::CString::new(name).ok()?;
    let mut value: i32 = 0;
    let mut len = std::mem::size_of::<i32>();
    // SAFETY: `value`/`len` describe a valid i32 buffer; no new value is set.
    let status = unsafe {
        sysctlbyname(
            name.as_ptr(),
            (&mut value as *mut i32).cast(),
            &mut len,
            std::ptr::null_mut(),
            0,
        )
    };
    (status == 0 && value > 0).then_some(value as usize)
}

/// Performance-core count when the platform exposes a P/E split.
pub(crate) fn detected_threads() -> Option<usize> {
    #[cfg(any(target_os = "ios", target_os = "macos"))]
    {
        let perf = sysctl_count("hw.perflevel0.physicalcpu");
        let all = sysctl_count("hw.physicalcpu")?;
        intra_op_threads(perf, all)
    }
    #[cfg(not(any(target_os = "ios", target_os = "macos")))]
    {
        None
    }
}

#[cfg(test)]
mod tests {
    use super::intra_op_threads;

    #[test]
    fn mixed_cores_use_performance_cores_only() {
        assert_eq!(intra_op_threads(Some(2), 6), Some(2));
    }

    #[test]
    fn uniform_or_unknown_cores_keep_the_default() {
        assert_eq!(intra_op_threads(Some(8), 8), None);
        assert_eq!(intra_op_threads(None, 6), None);
        assert_eq!(intra_op_threads(Some(0), 6), None);
    }
}
