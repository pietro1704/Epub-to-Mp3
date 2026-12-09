use super::*;

fn whole(chapters: &[i64]) -> Vec<QueueChapter> {
    chapters
        .iter()
        .map(|&chapter_index| QueueChapter {
            chapter_index,
            text_offset: 0,
        })
        .collect()
}

fn saved(chapter_index: i64, position_seconds: f64) -> ResumePoint {
    ResumePoint {
        chapter_index,
        position_seconds,
        text_offset: 0,
        estimated: false,
    }
}

fn target(
    saved: Option<ResumePoint>,
    reader: Option<i64>,
    queue: Vec<QueueChapter>,
) -> Option<RestoreTarget> {
    restore_target(&RestoreRequest {
        saved,
        reader_chapter_index: reader,
        queue,
    })
}

#[test]
fn a_relaunch_opens_the_saved_chapter_at_the_saved_time() {
    // Pietro, iPhone 16e, 2026-12-09: the reopened book was paused at the start of its first
    // chapter instead of where the listening stopped.
    let reopened = target(Some(saved(6, 754.25)), Some(0), whole(&[0, 4, 6])).unwrap();
    assert_eq!(reopened.queue_index, 2);
    assert_eq!(reopened.position_seconds, 754.25);
    assert!(reopened.exact);
}

#[test]
fn the_saved_chapter_is_found_by_its_number_after_the_queue_changed() {
    // Chapter 2 was kept on disk since the save: chapter 4 moved from queue position 1 to 2.
    let reopened = target(Some(saved(4, 30.0)), None, whole(&[0, 2, 4])).unwrap();
    assert_eq!((reopened.queue_index, reopened.position_seconds), (2, 30.0));
    assert!(reopened.exact);
}

#[test]
fn only_a_book_never_listened_to_opens_at_the_start_of_the_queue() {
    // The chapter being heard has no finished audio yet: loading chapter 0 in its place is what
    // sent the listener back to the start of the book.
    assert_eq!(
        target(Some(saved(6, 754.25)), Some(6), whole(&[0, 1, 2])),
        None
    );
    assert_eq!(target(Some(saved(6, 0.0)), None, whole(&[0])), None);
    // With no listening saved the reader's chapter decides, else the first chapter there is.
    let unheard = |reader| target(None, reader, whole(&[0, 4])).map(|found| found.queue_index);
    assert_eq!(unheard(Some(4)), Some(1));
    assert_eq!(unheard(Some(9)), Some(0));
    assert_eq!(unheard(None), Some(0));
    assert_eq!(target(None, Some(4), Vec::new()), None);
    assert_eq!(target(Some(saved(4, 30.0)), None, Vec::new()), None);
}

#[test]
fn a_time_is_only_reused_on_audio_that_starts_at_the_same_place() {
    let partial = |text_offset| {
        vec![QueueChapter {
            chapter_index: 4,
            text_offset,
        }]
    };
    let heard_from = |text_offset| ResumePoint {
        text_offset,
        ..saved(4, 90.0)
    };
    // A listening started in the middle of chapter 4 and its kept file starts there too.
    let same = target(Some(heard_from(1_200)), None, partial(1_200)).unwrap();
    assert_eq!(
        (same.queue_index, same.position_seconds, same.exact),
        (0, 90.0, true)
    );
    // The kept file is the whole chapter: 90 s there is another passage, so the chapter opens
    // without claiming the time.
    let other = target(Some(heard_from(1_200)), None, whole(&[4])).unwrap();
    assert_eq!(
        (other.queue_index, other.position_seconds, other.exact),
        (0, 0.0, false)
    );
    // An estimated clock keeps its time and says that it is not measured.
    let estimated = ResumePoint {
        estimated: true,
        ..saved(4, 90.0)
    };
    let approximate = target(Some(estimated), None, whole(&[0, 4])).unwrap();
    assert_eq!(
        (
            approximate.queue_index,
            approximate.position_seconds,
            approximate.exact
        ),
        (1, 90.0, false)
    );
    // A time that is not a place in the audio opens the chapter at its start.
    for seconds in [-3.0, f64::NAN, f64::INFINITY] {
        let unknown = target(Some(saved(4, seconds)), None, whole(&[4])).unwrap();
        assert_eq!(
            (unknown.position_seconds, unknown.exact),
            (0.0, false),
            "{seconds}"
        );
    }
}

#[test]
fn the_json_contract_carries_the_saved_place_and_the_refusal() {
    let reply = restore_target_json(
        r#"{"saved":{"chapterIndex":6,"positionSeconds":754.25,"textOffset":0},
            "readerChapterIndex":0,
            "queue":[{"chapterIndex":0},{"chapterIndex":6,"textOffset":0}]}"#,
    )
    .unwrap();
    let reply: serde_json::Value = serde_json::from_str(&reply).unwrap();
    assert_eq!(
        reply,
        serde_json::json!({"queueIndex": 1, "positionSeconds": 754.25, "exact": true})
    );
    let refused = restore_target_json(
        r#"{"saved":{"chapterIndex":6,"positionSeconds":10},"queue":[{"chapterIndex":0}]}"#,
    )
    .unwrap();
    assert_eq!(refused, "null");
    assert!(restore_target_json(r#"{"saved":{"chapterIndex":6}}"#).is_err());
}
