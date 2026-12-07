//! Whole-book reading progress shared by clients that display a saved position.

/// Percentage read, from 0 to 100. The unit (chapter or page) is zero-based.
/// Offset and length must use the same coordinate system. An unknown or empty
/// length counts only preceding units.
pub fn reading_progress_percent(index: i32, total: i32, offset: i32, length: i32) -> Option<i32> {
    if !(0..total).contains(&index) {
        return None;
    }
    let (offset, length) = if length > 0 {
        (offset.clamp(0, length), length)
    } else {
        (0, 1)
    };
    let length = i128::from(length);
    let completed = i128::from(index) * length + i128::from(offset);
    let book = i128::from(total) * length;
    Some((completed * 100 / book) as i32)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn counts_current_unit_and_rounds_down() {
        assert_eq!(reading_progress_percent(1, 2, 5, 10), Some(75));
        assert_eq!(reading_progress_percent(0, 3, 2, 3), Some(22));
        assert_eq!(reading_progress_percent(119, 120, 1, 1), Some(100));
    }

    #[test]
    fn handles_empty_units_and_out_of_bounds_positions() {
        assert_eq!(reading_progress_percent(1, 2, 5, 0), Some(50));
        assert_eq!(reading_progress_percent(1, 2, -1, 10), Some(50));
        assert_eq!(reading_progress_percent(1, 2, 20, 10), Some(100));
        assert_eq!(reading_progress_percent(2, 2, 0, 10), None);
        assert_eq!(reading_progress_percent(-1, 2, 0, 10), None);
        assert_eq!(reading_progress_percent(0, 0, 0, 10), None);
        assert_eq!(
            reading_progress_percent(i32::MAX - 1, i32::MAX, i32::MAX, i32::MAX),
            Some(100)
        );
    }
}
