use super::*;

const MINUTE_MS: f64 = 60_000.0;
const DAY_MS: f64 = 24.0 * 60.0 * MINUTE_MS;
const NOW_MS: f64 = 1_800_000_000_000.0;

fn request(idle_ms: Option<f64>, position_seconds: f64) -> ResumeRewindRequest {
    ResumeRewindRequest {
        paused_at_ms: idle_ms.map(|idle| NOW_MS - idle),
        now_ms: NOW_MS,
        position_seconds,
        ..ResumeRewindRequest::default()
    }
}

#[test]
fn pause_length_uses_five_minutes_and_one_day() {
    assert_eq!(pause_length(299.0), PauseLength::Micro);
    assert_eq!(pause_length(300.0), PauseLength::Short);
    assert_eq!(pause_length(86_399.0), PauseLength::Short);
    assert_eq!(pause_length(86_400.0), PauseLength::Long);
    assert_eq!(pause_length(-1.0), PauseLength::None);
    assert_eq!(pause_length(f64::NAN), PauseLength::None);
}

#[test]
fn a_micro_pause_with_its_rewind_off_resumes_where_it_stopped() {
    let mut micro = request(Some(4.0 * MINUTE_MS), 120.0);
    micro.micro_rewind_seconds = Some(0.0);
    let rewind = resume_rewind(&micro);
    assert_eq!(
        rewind,
        ResumeRewind {
            pause: PauseLength::Micro,
            rewind_seconds: 0.0,
            position_seconds: 120.0
        }
    );
}

#[test]
fn short_and_long_pauses_use_their_defaults() {
    let short = resume_rewind(&request(Some(5.0 * MINUTE_MS), 120.0));
    assert_eq!(
        short,
        ResumeRewind {
            pause: PauseLength::Short,
            rewind_seconds: 10.0,
            position_seconds: 110.0
        }
    );
    let long = resume_rewind(&request(Some(DAY_MS), 120.0));
    assert_eq!(
        long,
        ResumeRewind {
            pause: PauseLength::Long,
            rewind_seconds: 30.0,
            position_seconds: 90.0
        }
    );
}

#[test]
fn the_user_settings_choose_the_rewind_and_off_disables_it() {
    let mut short = request(Some(10.0 * MINUTE_MS), 300.0);
    short.short_rewind_seconds = Some(60.0);
    assert_eq!(resume_rewind(&short).rewind_seconds, 60.0);
    let mut long = request(Some(3.0 * DAY_MS), 300.0);
    long.long_rewind_seconds = Some(0.0);
    let off = resume_rewind(&long);
    assert_eq!(
        (off.pause, off.rewind_seconds, off.position_seconds),
        (PauseLength::Long, 0.0, 300.0)
    );
}

#[test]
fn an_unknown_setting_falls_back_to_its_default() {
    assert_eq!(valid_rewind_seconds(Some(7.0), 10), 10);
    assert_eq!(valid_rewind_seconds(Some(f64::NAN), 30), 30);
    assert_eq!(valid_rewind_seconds(None, 30), 30);
    assert_eq!(valid_rewind_seconds(Some(15.0), 10), 15);
    let mut long = request(Some(2.0 * DAY_MS), 300.0);
    long.long_rewind_seconds = Some(-5.0);
    assert_eq!(resume_rewind(&long).rewind_seconds, 30.0);
}

#[test]
fn the_rewind_never_leaves_the_chapter() {
    let rewind = resume_rewind(&request(Some(DAY_MS), 12.0));
    assert_eq!(
        (rewind.rewind_seconds, rewind.position_seconds),
        (12.0, 0.0)
    );
    let start = resume_rewind(&request(Some(DAY_MS), 0.0));
    assert_eq!((start.rewind_seconds, start.position_seconds), (0.0, 0.0));
    let negative = resume_rewind(&request(Some(DAY_MS), -3.0));
    assert_eq!(
        (negative.rewind_seconds, negative.position_seconds),
        (0.0, 0.0)
    );
}

#[test]
fn a_rewind_already_applied_when_saving_counts_toward_the_setting() {
    let mut saved_while_playing = request(Some(DAY_MS), 200.0);
    saved_while_playing.already_rewound_seconds = Some(15.0);
    let rewind = resume_rewind(&saved_while_playing);
    assert_eq!(
        (rewind.rewind_seconds, rewind.position_seconds),
        (15.0, 185.0)
    );
    let mut short = request(Some(10.0 * MINUTE_MS), 200.0);
    short.already_rewound_seconds = Some(15.0);
    assert_eq!(resume_rewind(&short).rewind_seconds, 0.0);
}

#[test]
fn no_pause_time_or_a_clock_that_went_back_means_no_rewind() {
    assert_eq!(resume_rewind(&request(None, 120.0)).rewind_seconds, 0.0);
    assert_eq!(
        resume_rewind(&request(Some(-DAY_MS), 120.0)).rewind_seconds,
        0.0
    );
}

#[test]
fn json_round_trip_and_options() {
    let reply = resume_rewind_json(
        r#"{"pausedAtMs":1000,"nowMs":86401000,"positionSeconds":95.5,"longRewindSeconds":60}"#,
    )
    .unwrap();
    assert_eq!(
        reply,
        r#"{"pause":"long","rewindSeconds":60.0,"positionSeconds":35.5}"#
    );
    assert!(resume_rewind_json(r#"{"positionSeconds":1}"#).is_err());
    assert_eq!(
        resume_rewind_options_json(),
        r#"{"options":[0,5,10,15,30,60],"shortRewindSeconds":10,"longRewindSeconds":30,"shortPauseSeconds":300.0,"longPauseSeconds":86400.0,"microOptions":[0,1,2,3,5],"microRewindSeconds":2}"#
    );
}

#[test]
fn a_resume_never_leaves_the_saved_chapter_or_lands_before_its_start() {
    // Reading position regression: a rewind is chapter-relative and never goes below 0.
    for position in [0.0, 3.0, 59.0, 400.0] {
        for paused_at in [Some(0.0), None] {
            let result = resume_rewind(&ResumeRewindRequest {
                paused_at_ms: paused_at,
                now_ms: 90_000_000.0,
                position_seconds: position,
                short_rewind_seconds: Some(60.0),
                long_rewind_seconds: Some(60.0),
                ..ResumeRewindRequest::default()
            });
            assert!(result.position_seconds >= 0.0);
            assert!(result.position_seconds <= position);
            if paused_at.is_none() {
                assert_eq!(
                    result.position_seconds, position,
                    "unknown pause keeps the place"
                );
            }
        }
    }
}
