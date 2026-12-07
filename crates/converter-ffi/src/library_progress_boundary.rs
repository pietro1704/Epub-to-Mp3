//! Reading progress from a saved chapter or page.

/// The whole-book percentage or -1 for an invalid index or total.
/// `index` is zero-based. `offset` and `length` use the same coordinate system.
#[no_mangle]
pub extern "C" fn converter_library_reading_progress_percent_v1(
    index: i32,
    total: i32,
    offset: i32,
    length: i32,
) -> i32 {
    converter_core::library_progress::reading_progress_percent(index, total, offset, length)
        .unwrap_or(-1)
}

#[cfg(test)]
#[test]
fn library_reading_progress_percent_maps_invalid_positions_to_the_sentinel() {
    assert_eq!(
        converter_library_reading_progress_percent_v1(1, 2, 5, 10),
        75
    );
    assert_eq!(
        converter_library_reading_progress_percent_v1(2, 2, 0, 10),
        -1
    );
}
