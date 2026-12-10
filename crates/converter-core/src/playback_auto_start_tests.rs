use super::*;

/// A book stopped at 754.25 s of chapter 6 (of 0..=9), reopened with the seek landed.
fn reopened() -> AutoStartRequest {
    AutoStartRequest {
        enabled: Some(true),
        cold_open: true,
        saved: Some(ResumePoint {
            chapter_index: 6,
            position_seconds: 754.25,
            text_offset: 0,
            estimated: false,
        }),
        first_chapter_index: 0,
        last_chapter_index: Some(9),
        saved_chapter_seconds: Some(1200.0),
        target_seconds: 754.25,
        target_exact: true,
        loaded_chapter_index: Some(6),
        current_seconds: Some(754.25),
        playing: false,
        other_audio_playing: false,
        paused_by_user: false,
        foreground: true,
    }
}

fn decision(request: &AutoStartRequest) -> (Action, &'static str) {
    let decision = decide(request);
    (decision.action, decision.reason)
}

#[test]
fn a_book_stopped_mid_way_starts_when_the_app_opens() {
    assert_eq!(decision(&reopened()), (Action::Start, "resume_on_open"));
}

#[test]
fn the_setting_is_on_until_the_user_chooses() {
    assert!(DEFAULT_ENABLED);
    let unset = AutoStartRequest {
        enabled: None,
        ..reopened()
    };
    assert_eq!(decide(&unset).action, Action::Start);
    assert_eq!(options_json(), r#"{"defaultEnabled":true}"#);
}

#[test]
fn turning_the_setting_off_keeps_the_book_paused() {
    let off = AutoStartRequest {
        enabled: Some(false),
        ..reopened()
    };
    assert_eq!(decision(&off), (Action::Skip, "disabled"));
}

#[test]
fn a_book_never_started_stays_paused() {
    let none = AutoStartRequest {
        saved: None,
        ..reopened()
    };
    assert_eq!(decision(&none), (Action::Skip, "never_started"));
    let top = AutoStartRequest {
        saved: Some(ResumePoint {
            chapter_index: 0,
            position_seconds: 0.2,
            text_offset: 0,
            estimated: false,
        }),
        target_seconds: 0.2,
        loaded_chapter_index: Some(0),
        current_seconds: Some(0.2),
        ..reopened()
    };
    assert_eq!(decision(&top), (Action::Skip, "never_started"));
}

#[test]
fn a_finished_book_stays_paused() {
    let end = AutoStartRequest {
        saved: Some(ResumePoint {
            chapter_index: 9,
            position_seconds: 899.0,
            text_offset: 0,
            estimated: false,
        }),
        saved_chapter_seconds: Some(900.0),
        target_seconds: 899.0,
        loaded_chapter_index: Some(9),
        current_seconds: Some(899.0),
        ..reopened()
    };
    assert_eq!(decision(&end), (Action::Skip, "finished"));
}

#[test]
fn the_start_waits_for_the_restored_seek() {
    // The queue is loaded at 0 s: playing now would start the chapter from its top.
    let at_zero = AutoStartRequest {
        current_seconds: Some(0.0),
        ..reopened()
    };
    assert_eq!(decision(&at_zero), (Action::Wait, "seek_pending"));
    let wrong_chapter = AutoStartRequest {
        loaded_chapter_index: Some(0),
        ..reopened()
    };
    assert_eq!(decide(&wrong_chapter).action, Action::Wait);
    let unknown = AutoStartRequest {
        current_seconds: None,
        ..reopened()
    };
    assert_eq!(decide(&unknown).action, Action::Wait);
    let landed = AutoStartRequest {
        current_seconds: Some(754.9),
        ..reopened()
    };
    assert_eq!(decide(&landed).action, Action::Start);
}

#[test]
fn nothing_else_playing_and_no_deliberate_pause() {
    let cases = [
        (
            AutoStartRequest {
                playing: true,
                ..reopened()
            },
            "already_playing",
        ),
        (
            AutoStartRequest {
                paused_by_user: true,
                ..reopened()
            },
            "paused_by_user",
        ),
        (
            AutoStartRequest {
                cold_open: false,
                ..reopened()
            },
            "not_cold_open",
        ),
        (
            AutoStartRequest {
                foreground: false,
                ..reopened()
            },
            "not_foreground",
        ),
        (
            AutoStartRequest {
                target_exact: false,
                ..reopened()
            },
            "approximate_position",
        ),
    ];
    for (request, reason) in cases {
        assert_eq!(decision(&request), (Action::Skip, reason));
    }
}

#[test]
fn the_json_boundary_answers_and_refuses_bad_input() {
    let reply = decide_json(
        r#"{"enabled":true,"coldOpen":true,
            "saved":{"chapterIndex":6,"positionSeconds":754.25},
            "firstChapterIndex":0,"lastChapterIndex":9,
            "targetSeconds":754.25,"targetExact":true,
            "loadedChapterIndex":6,"currentSeconds":754.25}"#,
    )
    .unwrap();
    assert_eq!(reply, r#"{"action":"start","reason":"resume_on_open"}"#);
    assert!(decide_json(r#"{"saved":{}}"#).is_err());
}

#[test]
fn other_apps_audio_does_not_stop_the_start() {
    // Pietro 12/10: the automatic start interrupts other apps. A client that still reports
    // `otherAudioPlaying` must not change the decision.
    let json = serde_json::json!({
        "coldOpen": true,
        "saved": {"chapterIndex": 6, "positionSeconds": 754.25},
        "firstChapterIndex": 0,
        "lastChapterIndex": 9,
        "targetSeconds": 754.25,
        "targetExact": true,
        "loadedChapterIndex": 6,
        "currentSeconds": 754.25,
        "otherAudioPlaying": true,
    });
    let answer = decide_json(&json.to_string()).unwrap();
    assert!(answer.contains("\"start\""), "{answer}");
}
