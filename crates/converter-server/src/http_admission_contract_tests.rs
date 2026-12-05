use super::*;
use crate::http_job_admission::JobAdmission;
use crate::http_upload_routes::local_source_roots;

/// A job whose worker is still running, so it holds capacity.
fn busy_job(state: &AppState, id: &str) {
    let mut snapshot = initial_job(id.into(), &CreateJob::default());
    snapshot.state = JobPhase::Running;
    let (events, _) = broadcast::channel(4);
    state.jobs.try_write().unwrap().insert(
        id.into(),
        Job {
            snapshot,
            events,
            cancellation: Default::default(),
            worker_active: true,
        },
    );
}

async fn convert(state: &AppState, upload_id: &str) -> axum::response::Response {
    let upload = state.config.paths.uploads_dir.join(upload_id);
    std::fs::create_dir_all(&upload).unwrap();
    std::fs::write(upload.join("source.epub"), b"invalid EPUB fixture").unwrap();
    create_job(
        State(state.clone()),
        axum::Json(CreateJob {
            upload_id: Some(upload_id.into()),
            ..Default::default()
        }),
    )
    .await
}

#[tokio::test]
async fn a_full_server_refuses_new_jobs_with_429_and_keeps_no_input_copy() {
    let root = TestRoot::new();
    let mut state = root.state();
    state.admission = JobAdmission::new(1, 1);
    busy_job(&state, "busy-1");
    busy_job(&state, "busy-2");

    let response = convert(&state, "upload-over-capacity").await;

    assert_eq!(response.status(), StatusCode::TOO_MANY_REQUESTS);
    assert!(response.headers().contains_key(header::RETRY_AFTER));
    let body = axum::body::to_bytes(response.into_body(), usize::MAX)
        .await
        .unwrap();
    assert!(String::from_utf8_lossy(&body).contains("CONVERTER_MAX_QUEUED_JOBS"));
    assert_eq!(state.jobs.read().await.len(), 2, "no job may be created");
    assert!(
        std::fs::read_dir(&state.config.paths.job_inputs_dir)
            .map(|mut entries| entries.next().is_none())
            .unwrap_or(true),
        "a refused job must not copy its input"
    );
}

#[tokio::test]
async fn a_server_below_capacity_still_accepts_a_job() {
    let root = TestRoot::new();
    let mut state = root.state();
    state.admission = JobAdmission::new(1, 1);
    busy_job(&state, "busy-1");

    let response = convert(&state, "upload-within-capacity").await;

    assert_eq!(response.status(), StatusCode::OK);
}

#[tokio::test]
async fn finished_jobs_do_not_count_against_capacity() {
    let root = TestRoot::new();
    let mut state = root.state();
    state.admission = JobAdmission::new(1, 0);
    busy_job(&state, "done");
    state
        .jobs
        .write()
        .await
        .get_mut("done")
        .unwrap()
        .worker_active = false;

    assert_eq!(convert(&state, "after-done").await.status(), StatusCode::OK);
}

#[tokio::test]
async fn resume_is_refused_while_the_server_is_full() {
    let root = TestRoot::new();
    let mut state = root.state();
    state.admission = JobAdmission::new(1, 0);
    busy_job(&state, "busy-1");
    let mut interrupted = initial_job("interrupted".into(), &CreateJob::default());
    interrupted.state = JobPhase::Interrupted;
    let (events, _) = broadcast::channel(4);
    state.jobs.write().await.insert(
        "interrupted".into(),
        Job {
            snapshot: interrupted,
            events,
            cancellation: Default::default(),
            worker_active: false,
        },
    );

    let response = resume_job(AxumPath("interrupted".into()), State(state)).await;

    assert_eq!(response.status(), StatusCode::TOO_MANY_REQUESTS);
}

#[test]
fn local_sources_never_default_to_the_home_directory() {
    let extra = std::ffi::OsString::from("/srv/books:relative/ignored");
    let roots = local_source_roots(Some("/work".into()), Some(&extra));
    assert!(roots.contains(&"/srv/books".into()) && roots.contains(&"/work".into()));
    assert!(!roots.iter().any(|root| root.ends_with("relative/ignored")));
    if let Some(home) = std::env::var_os("HOME") {
        assert!(!roots.contains(&home.into()), "$HOME must be opt-in");
    }
}
