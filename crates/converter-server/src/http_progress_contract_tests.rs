use super::*;
use crate::http_output_routes::fulltext;

fn progress(line: usize) -> ProgressEvent {
    serde_json::from_value(serde_json::json!({
        "jobId":"long-job", "state":"running", "chapterIndex":1, "chaptersTotal":3,
        "chaptersCompleted":1, "percent":33.0, "engine":"piper",
        "message":format!("synthesizing segment {line} of the long chapter")
    }))
    .unwrap()
}

#[tokio::test]
async fn a_progress_event_stays_small_however_long_the_job_has_run() {
    let root = TestRoot::new();
    let state = root.state();
    let mut snapshot = initial_job("long-job".into(), &CreateJob::default());
    snapshot.state = JobPhase::Running;
    let (events, _keep) = broadcast::channel(8);
    state.jobs.write().await.insert(
        "long-job".into(),
        Job {
            snapshot,
            events: events.clone(),
            cancellation: Default::default(),
            worker_active: true,
        },
    );
    let response = stream_job(AxumPath("long-job".into()), State(state.clone())).await;
    let mut stream = response.into_body().into_data_stream();
    // The subscription snapshot is the one full document.
    assert!(stream.next().await.unwrap().is_ok());
    let mut largest = 0;
    for line in 0..600 {
        record_progress(&state.jobs, &events, progress(line));
        let message = tokio::time::timeout(Duration::from_secs(1), stream.next())
            .await
            .unwrap()
            .unwrap()
            .unwrap();
        largest = largest.max(message.len());
    }
    assert!(
        largest < 1024,
        "a per-segment progress message carried {largest} bytes"
    );
}

#[tokio::test]
async fn an_unchanged_input_is_not_parsed_again_for_the_next_fulltext_request() {
    let root = TestRoot::new();
    let state = root.state();
    let mut snapshot = initial_job("reload-job".into(), &CreateJob::default());
    snapshot.state = JobPhase::Finished;
    let (events, _) = broadcast::channel(8);
    state.jobs.write().await.insert(
        "reload-job".into(),
        Job {
            snapshot,
            events,
            cancellation: Default::default(),
            worker_active: false,
        },
    );
    let directory = state.config.paths.job_inputs_dir.join("reload-job");
    std::fs::create_dir_all(&directory).unwrap();
    let input = directory.join("book.epub");
    let book = std::fs::read(concat!(
        env!("CARGO_MANIFEST_DIR"),
        "/../../tests/fixtures/epubs/test_multifeature.epub"
    ))
    .unwrap();
    std::fs::write(&input, &book).unwrap();
    let modified = std::fs::metadata(&input).unwrap().modified().unwrap();

    let first = fulltext(AxumPath("reload-job".into()), State(state.clone())).await;
    assert_eq!(first.status(), StatusCode::OK);
    let first = axum::body::to_bytes(first.into_body(), usize::MAX)
        .await
        .unwrap();

    // Same size and modification time: the identity of the input did not change, so
    // a parse of these bytes would now fail while a cached result still answers.
    std::fs::write(&input, vec![0u8; book.len()]).unwrap();
    std::fs::File::options()
        .write(true)
        .open(&input)
        .unwrap()
        .set_modified(modified)
        .unwrap();
    let second = fulltext(AxumPath("reload-job".into()), State(state)).await;
    assert_eq!(second.status(), StatusCode::OK);
    let second = axum::body::to_bytes(second.into_body(), usize::MAX)
        .await
        .unwrap();
    assert_eq!(first, second);
}
