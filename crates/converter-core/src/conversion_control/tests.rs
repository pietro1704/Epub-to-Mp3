use super::*;

#[test]
fn pending_priority_rotates_selected_source_order_and_wraps() {
    let control = ConversionControl::new();
    control.prioritize(4).unwrap();
    control.attach(&[0, 2, 4, 6]).unwrap();
    assert_eq!(control.take().unwrap(), Some(4));
    assert_eq!(control.take().unwrap(), Some(6));
    assert_eq!(control.take().unwrap(), Some(0));
    assert_eq!(control.take().unwrap(), Some(2));
    assert_eq!(control.take().unwrap(), None);
}

#[test]
fn priority_changes_only_unstarted_selected_chapters() {
    let control = ConversionControl::new();
    control.attach(&[0, 1, 2, 3]).unwrap();
    assert_eq!(control.take().unwrap(), Some(0));
    control.prioritize(3).unwrap();
    assert_eq!(control.take().unwrap(), Some(3));
    assert_eq!(
        control.prioritize(0),
        Err(ConversionControlError::UnavailableChapter(0))
    );
    assert_eq!(
        control.prioritize(8),
        Err(ConversionControlError::UnavailableChapter(8))
    );
    assert_eq!(control.take().unwrap(), Some(1));
    assert_eq!(control.take().unwrap(), Some(2));
}

#[test]
fn playback_window_holds_distant_chapters_and_moves_with_navigation() {
    let control = ConversionControl::new();
    control.set_playback_window(3, 1);
    control.attach(&[0, 1, 2, 3, 4, 5, 6]).unwrap();
    assert_eq!(control.take().unwrap(), Some(3));
    assert_eq!(control.take().unwrap(), Some(4));

    let waiting = control.clone();
    let (tx, rx) = std::sync::mpsc::channel();
    let worker = std::thread::spawn(move || tx.send(waiting.take().unwrap()).unwrap());
    assert!(rx
        .recv_timeout(std::time::Duration::from_millis(20))
        .is_err());
    control.set_playback_window(5, 1);
    assert_eq!(
        rx.recv_timeout(std::time::Duration::from_secs(1)).unwrap(),
        Some(5)
    );
    worker.join().unwrap();
    assert_eq!(control.take().unwrap(), Some(6));
}

#[test]
fn playback_window_can_reject_an_in_flight_chapter_and_requeue_it() {
    let control = ConversionControl::new();
    control.set_playback_window(0, 1);
    control.attach(&[0, 1, 2]).unwrap();
    assert_eq!(control.take().unwrap(), Some(0));
    assert!(control.chapter_is_in_playback_window(0));

    control.set_playback_window(2, 1);
    assert!(!control.chapter_is_in_playback_window(0));
    control.requeue(0).unwrap();
    assert_eq!(control.take().unwrap(), Some(2));
}

#[test]
fn invalid_pending_target_is_rejected_when_selection_attaches() {
    let control = ConversionControl::new();
    control.prioritize(9).unwrap();
    assert_eq!(
        control.attach(&[0, 1]),
        Err(ConversionControlError::UnavailableChapter(9))
    );
}

#[test]
fn clones_share_cancellation_and_queue_but_other_invocations_do_not() {
    let control = ConversionControl::new();
    let cloned = control.clone();
    cloned.cancel();
    assert!(control.cancellation_token().is_cancelled());
    assert!(!ConversionControl::new().cancellation_token().is_cancelled());
}

#[test]
fn recovery_job_is_owned_safe_and_immutable_after_attach() {
    let control = ConversionControl::new();
    {
        let source = String::from("previous-job");
        control.set_recovery_job(&source).unwrap();
    }
    assert_eq!(control.recover_job().as_deref(), Some("previous-job"));
    assert_eq!(
        control.set_recovery_job("../outside"),
        Err(ConversionControlError::InvalidRecoveryJob)
    );
    control.attach(&[0]).unwrap();
    assert_eq!(
        control.set_recovery_job("other"),
        Err(ConversionControlError::AlreadyAttached)
    );
}

#[test]
fn pausing_after_last_chapter_does_not_block_empty_queue() {
    let control = ConversionControl::new();
    control.attach(&[0]).unwrap();
    assert_eq!(control.take().unwrap(), Some(0));
    control.set_paused(true);
    let cloned = control.clone();
    let (tx, rx) = std::sync::mpsc::channel();
    let waiting = std::thread::spawn(move || tx.send(cloned.take()).unwrap());
    let result = rx.recv_timeout(std::time::Duration::from_secs(1));
    control.set_paused(false);
    waiting.join().unwrap();
    assert_eq!(
        result.expect("empty queue must not wait for resource policy"),
        Ok(None)
    );
}

#[test]
fn a_streaming_seek_holds_background_work_until_its_first_segment() {
    let _serial = SEEK_TEST_GATE.lock().unwrap_or_else(|e| e.into_inner());
    let streaming = ConversionControl::new();
    streaming.set_playback_window(0, 3);
    streaming.attach(&[0, 1, 2]).unwrap();
    assert_eq!(streaming.take().unwrap(), Some(0));
    assert!(!streaming.preempts(0), "no seek yet");
    streaming.prioritize(2).unwrap();
    assert!(streaming.preempts(0), "the chapter in progress must yield");
    assert!(
        !streaming.preempts(2),
        "the target does not yield to itself"
    );

    // Background work (not streaming) rests until the target produced its first segment.
    let release = streaming.clone();
    let releaser = std::thread::spawn(move || {
        std::thread::sleep(std::time::Duration::from_millis(250));
        release.note_segment_done(2);
    });
    let started = std::time::Instant::now();
    wait_for_foreground(false, &|| false, std::time::Duration::from_secs(5));
    assert!(started.elapsed() >= std::time::Duration::from_millis(240));
    releaser.join().unwrap();
    let started = std::time::Instant::now();
    wait_for_foreground(false, &|| false, std::time::Duration::from_secs(5));
    assert!(started.elapsed() < std::time::Duration::from_millis(100));

    // The streaming job itself, cancellation and a dropped control never wait.
    streaming.prioritize(2).unwrap();
    let started = std::time::Instant::now();
    wait_for_foreground(true, &|| false, std::time::Duration::from_secs(5));
    wait_for_foreground(false, &|| true, std::time::Duration::from_secs(5));
    streaming.cancel();
    wait_for_foreground(false, &|| false, std::time::Duration::from_secs(5));
    assert!(started.elapsed() < std::time::Duration::from_millis(100));
    let dropped = ConversionControl::new();
    dropped.set_playback_window(0, 3);
    dropped.attach(&[0, 1, 2]).unwrap();
    assert_eq!(dropped.take().unwrap(), Some(0));
    dropped.prioritize(1).unwrap();
    drop(dropped);
    let started = std::time::Instant::now();
    wait_for_foreground(false, &|| false, std::time::Duration::from_secs(5));
    assert!(started.elapsed() < std::time::Duration::from_millis(100));
}

#[test]
fn a_listening_seek_also_holds_background_work_until_its_first_segment() {
    let _serial = SEEK_TEST_GATE.lock().unwrap_or_else(|e| e.into_inner());
    let position = |chapter| crate::tts_session::ListeningPosition {
        version: 2,
        chapter_index: chapter,
        text_offset: 0,
        anchor: None,
    };
    let control = ConversionControl::new();
    control.set_listening_position(position(0)).unwrap();
    let release = control.clone();
    let releaser = std::thread::spawn(move || {
        std::thread::sleep(std::time::Duration::from_millis(250));
        release.note_segment_done(0);
    });
    let started = std::time::Instant::now();
    wait_for_foreground(false, &|| false, std::time::Duration::from_secs(5));
    assert!(started.elapsed() >= std::time::Duration::from_millis(240));
    releaser.join().unwrap();
    // The same position again changes nothing and holds nothing.
    control.set_listening_position(position(0)).unwrap();
    let started = std::time::Instant::now();
    wait_for_foreground(false, &|| false, std::time::Duration::from_secs(5));
    assert!(started.elapsed() < std::time::Duration::from_millis(100));
    // Moving to another chapter holds again, until that chapter delivers a segment.
    control.set_listening_position(position(3)).unwrap();
    control.note_segment_done(0);
    let release = control.clone();
    let releaser = std::thread::spawn(move || {
        std::thread::sleep(std::time::Duration::from_millis(250));
        release.note_segment_done(3);
    });
    let started = std::time::Instant::now();
    wait_for_foreground(false, &|| false, std::time::Duration::from_secs(5));
    assert!(started.elapsed() >= std::time::Duration::from_millis(240));
    releaser.join().unwrap();
}

#[test]
fn a_seek_outside_the_playback_window_does_not_preempt_or_hold_anything() {
    let _serial = SEEK_TEST_GATE.lock().unwrap_or_else(|e| e.into_inner());
    let control = ConversionControl::new();
    control.set_playback_window(0, 1);
    control.attach(&[0, 1, 2, 3]).unwrap();
    assert_eq!(control.take().unwrap(), Some(0));
    control.prioritize(3).unwrap();
    assert!(
        !control.preempts(0),
        "an ineligible target would only stall the job"
    );
    let started = std::time::Instant::now();
    wait_for_foreground(false, &|| false, std::time::Duration::from_secs(5));
    assert!(started.elapsed() < std::time::Duration::from_millis(100));
}

#[test]
fn a_deferred_chapter_is_generated_only_once_it_is_asked_for() {
    let control = ConversionControl::new();
    control.attach_with_deferred(&[2, 3], &[0, 1]).unwrap();
    assert_eq!(control.activated_chapters(), 0);
    control.set_playback_window(2, 1);
    assert_eq!(control.take().unwrap(), Some(2));
    control.prioritize(1).unwrap();
    assert_eq!(control.activated_chapters(), 1);
    control.set_playback_window(1, 1);
    assert_eq!(control.take().unwrap(), Some(1));
    assert!(
        control.prioritize(7).is_err(),
        "unknown chapters stay refused"
    );
}

#[test]
fn a_stuck_hold_costs_a_background_job_one_bounded_wait_not_one_per_segment() {
    let _serial = SEEK_TEST_GATE.lock().unwrap_or_else(|e| e.into_inner());
    let control = ConversionControl::new();
    control
        .set_listening_position(crate::tts_session::ListeningPosition {
            version: 2,
            chapter_index: 0,
            text_offset: 0,
            anchor: None,
        })
        .unwrap();
    let max = std::time::Duration::from_millis(300);
    let started = std::time::Instant::now();
    for _ in 0..10 {
        wait_for_foreground(false, &|| false, max);
    }
    assert!(
        started.elapsed() < std::time::Duration::from_millis(800),
        "ten segments waited {:?}",
        started.elapsed()
    );
    drop(control);
}

#[test]
fn a_finished_listening_job_releases_the_hold_while_its_control_is_alive() {
    let _serial = SEEK_TEST_GATE.lock().unwrap_or_else(|e| e.into_inner());
    let control = ConversionControl::new();
    control
        .set_listening_position(crate::tts_session::ListeningPosition {
            version: 2,
            chapter_index: 1,
            text_offset: 0,
            anchor: None,
        })
        .unwrap();
    control.release_foreground();
    let started = std::time::Instant::now();
    wait_for_foreground(false, &|| false, std::time::Duration::from_secs(5));
    assert!(started.elapsed() < std::time::Duration::from_millis(100));
}
