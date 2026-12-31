//! Where a chapter that finished converting enters a live playback queue.

/// Position in `queued` (book chapter numbers in play order, `current` being the one that
/// plays) where the newly converted chapter `arrived` goes.
///
/// A chapter later in the book than the playing one goes in book order among the chapters
/// still to play, before any chapter queued after the book wrapped to its start. A chapter
/// earlier than the playing one, or an unknown `current`, goes to the end.
pub fn insert_position(queued: &[i32], current: usize, arrived: i32) -> usize {
    let Some(&playing) = queued.get(current) else {
        return queued.len();
    };
    if arrived <= playing {
        return queued.len();
    }
    queued
        .iter()
        .enumerate()
        .skip(current + 1)
        .find(|&(_, &chapter)| chapter > arrived || chapter < playing)
        .map_or(queued.len(), |(position, _)| position)
}

#[cfg(test)]
mod tests {
    use super::insert_position;

    #[test]
    fn a_later_chapter_goes_in_book_order_after_the_playing_one() {
        assert_eq!(insert_position(&[0, 20], 0, 1), 1);
        assert_eq!(insert_position(&[0, 1, 20], 0, 5), 2);
        assert_eq!(insert_position(&[0, 1, 20], 1, 5), 2);
        assert_eq!(insert_position(&[0, 20], 0, 21), 2);
    }

    #[test]
    fn a_chapter_before_the_playing_one_goes_to_the_end() {
        assert_eq!(insert_position(&[5, 6], 0, 1), 2);
        assert_eq!(insert_position(&[0, 20], 1, 1), 2);
        assert_eq!(insert_position(&[5, 6], 0, 5), 2);
    }

    #[test]
    fn a_later_chapter_goes_before_the_chapters_queued_after_the_wrap() {
        assert_eq!(insert_position(&[10, 11, 0], 0, 12), 2);
        assert_eq!(insert_position(&[10, 11, 0, 2], 2, 1), 3);
    }

    #[test]
    fn an_unknown_playing_chapter_or_an_empty_queue_appends() {
        assert_eq!(insert_position(&[], 0, 3), 0);
        assert_eq!(insert_position(&[1, 2], 7, 3), 2);
    }
}
