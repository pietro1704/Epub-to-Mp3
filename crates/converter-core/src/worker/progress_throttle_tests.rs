fn segment_progress(segment: usize, engine: &str) -> ProgressEvent {
    ProgressEvent {
        render_progress: None,
        job_id: "throttled".into(),
        state: "running".into(),
        chapter_index: Some(0),
        chapters_total: 1,
        chapters_completed: 0,
        percent: 0.0,
        engine: Some(engine.into()),
        model_id: None,
        voice: None,
        fallback_used: false,
        message: format!("Using {engine} for segment {segment}"),
    }
}

#[test]
fn per_segment_progress_is_throttled_and_transitions_always_pass() {
    let root = tempfile::tempdir().unwrap();
    let paths = crate::paths::resolve_paths_from(
        std::collections::HashMap::<String, String>::new(),
        root.path().to_path_buf(),
    );
    let events = Arc::new(Mutex::new(Vec::<ProgressEvent>::new()));
    let recorded = Arc::clone(&events);
    let worker = ConversionWorker::new(AppConfig::from_paths(paths))
        .unwrap()
        .with_progress(Arc::new(move |event| recorded.lock().unwrap().push(event)));
    for segment in 0..200 {
        worker.emit(segment_progress(segment, "piper"));
    }
    worker.emit(segment_progress(200, "system"));
    worker.emit(ProgressEvent {
        state: "completed".into(),
        ..segment_progress(201, "system")
    });
    let events = events.lock().unwrap();
    assert!(
        events.len() <= 10,
        "a 200-segment chapter forwarded {} progress events",
        events.len()
    );
    assert_eq!(events[0].message, "Using piper for segment 0");
    assert!(
        events
            .iter()
            .any(|event| event.state == "running" && event.engine.as_deref() == Some("system")),
        "a provider change must always reach the client"
    );
    assert_eq!(events.last().unwrap().state, "completed");
}
