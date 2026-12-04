/// Rust-owned stall state of a running conversion, as JSON
/// (`converter_core::conversion_liveness`). Read-only: it never cancels the job.
#[no_mangle]
pub extern "system" fn Java_com_pietrocode_epubtomp3_flutter_1app_MainActivity_nativeConversionLiveness(
    mut env: JNIEnv<'_>,
    _activity: JObject<'_>,
    output: JString<'_>,
    started_at_unix_ms: jlong,
) -> jstring {
    super::panic_boundary::jni_guard(
        env.get_raw(),
        "Java_com_pietrocode_epubtomp3_flutter_1app_MainActivity_nativeConversionLiveness",
        std::ptr::null_mut(),
        || {
            let output = match read_string(&mut env, output) {
                Ok(value) => value,
                Err(_) => return std::ptr::null_mut(),
            };
            let started_at = std::time::UNIX_EPOCH
                + std::time::Duration::from_millis(started_at_unix_ms.max(0) as u64);
            let liveness = converter_core::conversion_liveness::conversion_liveness(
                Path::new(&output),
                started_at,
                std::time::SystemTime::now(),
            );
            env.new_string(liveness.to_json())
                .map_or(std::ptr::null_mut(), |value| value.into_raw())
        },
    )
}
