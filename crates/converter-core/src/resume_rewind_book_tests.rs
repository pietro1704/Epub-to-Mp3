//! Card RESUME-REWIND-PER-BOOK: a micro pause and each book's own rewind values.
use super::*;

const MINUTE_MS: f64 = 60_000.0;
const DAY_MS: f64 = 24.0 * 60.0 * MINUTE_MS;
const NOW_MS: f64 = 1_800_000_000_000.0;

fn paused_for(idle_ms: f64, position_seconds: f64) -> ResumeRewindRequest {
    ResumeRewindRequest {
        paused_at_ms: Some(NOW_MS - idle_ms),
        now_ms: NOW_MS,
        position_seconds,
        ..ResumeRewindRequest::default()
    }
}

#[test]
fn a_pause_under_five_minutes_is_a_micro_pause_that_steps_back_two_seconds() {
    assert_eq!(pause_length(0.0), PauseLength::Micro);
    assert_eq!(pause_length(299.0), PauseLength::Micro);
    assert_eq!(pause_length(300.0), PauseLength::Short);
    assert_eq!(pause_length(-1.0), PauseLength::None);
    let rewind = resume_rewind(&paused_for(4.0 * MINUTE_MS, 120.0));
    assert_eq!(
        rewind,
        ResumeRewind {
            pause: PauseLength::Micro,
            rewind_seconds: 2.0,
            position_seconds: 118.0
        }
    );
}

#[test]
fn the_micro_rewind_has_its_own_choices_and_off() {
    for (choice, expected) in [(0.0, 0.0), (1.0, 1.0), (3.0, 3.0), (5.0, 5.0), (10.0, 2.0)] {
        let mut request = paused_for(MINUTE_MS, 120.0);
        request.micro_rewind_seconds = Some(choice);
        assert_eq!(
            resume_rewind(&request).rewind_seconds,
            expected,
            "micro {choice}"
        );
    }
}

#[test]
fn a_book_value_wins_over_the_global_one_and_falls_back_when_missing_or_invalid() {
    let mut short = paused_for(10.0 * MINUTE_MS, 300.0);
    short.short_rewind_seconds = Some(15.0);
    short.book_short_rewind_seconds = Some(60.0);
    assert_eq!(resume_rewind(&short).rewind_seconds, 60.0, "the book's own");
    short.book_short_rewind_seconds = Some(0.0);
    assert_eq!(resume_rewind(&short).rewind_seconds, 0.0, "the book's Off");
    short.book_short_rewind_seconds = Some(7.0);
    assert_eq!(
        resume_rewind(&short).rewind_seconds,
        15.0,
        "invalid: the global value"
    );
    short.book_short_rewind_seconds = None;
    assert_eq!(
        resume_rewind(&short).rewind_seconds,
        15.0,
        "use default: the global value"
    );
    short.short_rewind_seconds = None;
    assert_eq!(
        resume_rewind(&short).rewind_seconds,
        10.0,
        "no global: converter-core's"
    );

    let mut long = paused_for(2.0 * DAY_MS, 300.0);
    long.book_long_rewind_seconds = Some(5.0);
    assert_eq!(resume_rewind(&long).rewind_seconds, 5.0);
    let mut micro = paused_for(MINUTE_MS, 300.0);
    micro.micro_rewind_seconds = Some(0.0);
    micro.book_micro_rewind_seconds = Some(3.0);
    assert_eq!(resume_rewind(&micro).rewind_seconds, 3.0);
}

#[test]
fn a_place_chosen_after_any_pause_plays_exactly_from_there() {
    for (idle_ms, label) in [
        (MINUTE_MS, "micro"),
        (10.0 * MINUTE_MS, "short"),
        (DAY_MS, "one day"),
        (3.0 * DAY_MS, "long"),
    ] {
        let mut moved = paused_for(idle_ms, 120.0);
        moved.moved_after_pause = Some(true);
        let reply = resume_rewind(&moved);
        assert_eq!(
            reply.rewind_seconds, 0.0,
            "{label} pause: the listener picked that spot"
        );
        assert_eq!(reply.position_seconds, 120.0, "{label} pause");
    }
}

#[test]
fn a_position_saved_while_playing_already_covers_a_micro_pause() {
    let mut saved = paused_for(MINUTE_MS, 120.0);
    saved.already_rewound_seconds = Some(15.0);
    assert_eq!(resume_rewind(&saved).rewind_seconds, 0.0);
}

#[test]
fn the_json_carries_book_values_and_the_options_list_micro_choices() {
    let reply = resume_rewind_json(
        r#"{"pausedAtMs":1000,"nowMs":61000,"positionSeconds":95.5,"bookMicroRewindSeconds":5,"movedAfterPause":false}"#,
    )
    .unwrap();
    assert_eq!(
        reply,
        r#"{"pause":"micro","rewindSeconds":5.0,"positionSeconds":90.5}"#
    );
    assert_eq!(
        resume_rewind_options_json(),
        r#"{"options":[0,5,10,15,30,60],"shortRewindSeconds":10,"longRewindSeconds":30,"shortPauseSeconds":300.0,"longPauseSeconds":86400.0,"microOptions":[0,1,2,3,5],"microRewindSeconds":2}"#
    );
}
