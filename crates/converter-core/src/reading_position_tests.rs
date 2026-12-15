use super::*;

fn save(resolved: bool, chapter: i64, count: Option<i64>) -> SaveDecision {
    decide_save(&SaveRequest {
        restore_resolved: resolved,
        candidate: PositionChapter {
            chapter_index: chapter,
        },
        chapter_count: count,
    })
}

#[test]
fn a_reader_that_has_not_restored_never_overwrites_the_saved_position() {
    // Leaving the book while it still reparses holds chapter 0: that is a default, not a place.
    let decision = save(false, 0, None);
    assert!(!decision.write);
    assert_eq!(decision.reason, SaveReason::RestorePending);
    assert!(!save(false, 7, Some(40)).write);
}

#[test]
fn a_restored_reader_always_persists_where_the_user_is() {
    for chapter in [0, 1, 12, 39] {
        let decision = save(true, chapter, Some(40));
        assert!(decision.write, "chapter {chapter}");
        assert_eq!(decision.reason, SaveReason::Accepted);
    }
    assert!(save(true, 5, None).write);
}

#[test]
fn a_chapter_outside_the_book_is_not_written() {
    assert_eq!(save(true, -1, Some(10)).reason, SaveReason::OutOfRange);
    assert_eq!(save(true, 10, Some(10)).reason, SaveReason::OutOfRange);
    assert!(!save(true, 10, Some(10)).write);
}

fn restore(saved: i64, count: i64) -> Option<RestoreTarget> {
    restore_target(&RestoreRequest {
        saved_chapter_index: saved,
        chapter_count: count,
    })
}

#[test]
fn a_reparsed_book_reopens_the_saved_chapter() {
    assert_eq!(
        restore(12, 40),
        Some(RestoreTarget {
            chapter_index: 12,
            exact: true
        })
    );
    assert_eq!(restore(0, 40).unwrap().chapter_index, 0);
}

#[test]
fn a_reparse_with_fewer_chapters_opens_the_last_chapter_not_the_first() {
    let target = restore(30, 20).unwrap();
    assert_eq!(target.chapter_index, 19);
    assert!(!target.exact);
    assert_eq!(restore(-3, 20).unwrap().chapter_index, 0);
}

#[test]
fn a_book_without_chapters_has_no_restore_target() {
    assert_eq!(restore(5, 0), None);
}

#[test]
fn json_round_trips_for_clients() {
    assert_eq!(
        decide_save_json(r#"{"restoreResolved":false,"candidate":{"chapterIndex":0}}"#).unwrap(),
        r#"{"write":false,"reason":"restore-pending"}"#
    );
    assert_eq!(
        restore_target_json(r#"{"savedChapterIndex":30,"chapterCount":20}"#).unwrap(),
        r#"{"chapterIndex":19,"exact":false}"#
    );
    assert_eq!(
        restore_target_json(r#"{"savedChapterIndex":3,"chapterCount":0}"#).unwrap(),
        "null"
    );
    assert!(decide_save_json(r#"{"candidate":{"chapterIndex":0}}"#).is_err());
}

fn opens(saved: Option<i64>, current: i64, chars: &[i64]) -> Option<i64> {
    opening_target(&OpeningRequest {
        saved_chapter_index: saved,
        current_chapter_index: current,
        chapter_chars: chars.to_vec(),
    })
    .map(|target| target.chapter_index)
}

#[test]
fn a_never_read_book_skips_the_cover_and_a_short_preface() {
    assert_eq!(opens(None, 0, &[5, 300, 4_000]), Some(2));
    assert_eq!(opens(None, 0, &[5, 300]), Some(0));
    assert_eq!(opens(None, 0, &[]), None);
}

#[test]
fn a_saved_chapter_zero_reopens_there_and_a_held_chapter_is_kept() {
    assert_eq!(opens(Some(0), 2, &[5, 300, 4_000]), Some(0));
    assert_eq!(opens(Some(9), 0, &[5, 4_000]), Some(1));
    assert_eq!(opens(None, 1, &[5, 300, 4_000]), Some(1));
    assert_eq!(opens(None, 9, &[5, 300]), Some(1));
}

#[test]
fn the_opening_request_reads_without_the_optional_fields() {
    let response = opening_target_json(r#"{"chapterChars":[5,4000]}"#).unwrap();
    assert_eq!(response, r#"{"chapterIndex":1,"exact":true}"#);
}
