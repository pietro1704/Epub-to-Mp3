//! Bounds on the jobs one server process accepts, so an unauthenticated client
//! cannot exhaust disk, threads or CPU by creating jobs without limit.
use super::http_runtime_state::Job;
use axum::http::{header, StatusCode};
use axum::response::{IntoResponse, Response};
use axum::Json;
use std::collections::HashMap;
use std::sync::Arc;
use tokio::sync::Semaphore;

pub(super) const MAX_CONCURRENT_VARIABLE: &str = "CONVERTER_MAX_CONCURRENT_JOBS";
pub(super) const MAX_QUEUED_VARIABLE: &str = "CONVERTER_MAX_QUEUED_JOBS";
const DEFAULT_CONCURRENT_JOBS: usize = 2;
const DEFAULT_QUEUED_JOBS: usize = 8;

#[derive(Clone)]
pub(super) struct JobAdmission {
    max_concurrent: usize,
    max_queued: usize,
    /// One permit per worker allowed to run at once; the rest wait queued.
    pub(super) slots: Arc<Semaphore>,
}

impl Default for JobAdmission {
    fn default() -> Self {
        Self::new(DEFAULT_CONCURRENT_JOBS, DEFAULT_QUEUED_JOBS)
    }
}

impl JobAdmission {
    pub(super) fn new(max_concurrent: usize, max_queued: usize) -> Self {
        let max_concurrent = max_concurrent.max(1);
        Self {
            max_concurrent,
            max_queued,
            slots: Arc::new(Semaphore::new(max_concurrent)),
        }
    }

    pub(super) fn from_environment() -> Self {
        let read = |name: &str, default: usize| {
            std::env::var(name)
                .ok()
                .and_then(|value| value.trim().parse::<usize>().ok())
                .unwrap_or(default)
        };
        Self::new(
            read(MAX_CONCURRENT_VARIABLE, DEFAULT_CONCURRENT_JOBS),
            read(MAX_QUEUED_VARIABLE, DEFAULT_QUEUED_JOBS),
        )
    }

    /// Whether the jobs with a live worker already fill the running and queued capacity.
    pub(super) fn is_full(&self, jobs: &HashMap<String, Job>) -> bool {
        jobs.values().filter(|job| job.worker_active).count()
            >= self.max_concurrent + self.max_queued
    }

    /// `429` telling the client why and when to retry.
    pub(super) fn refusal(&self) -> Response {
        let detail = format!(
            "The server is busy: {} conversions are running or queued. Retry when one finishes, \
             or raise {MAX_CONCURRENT_VARIABLE} / {MAX_QUEUED_VARIABLE}.",
            self.max_concurrent + self.max_queued
        );
        (
            StatusCode::TOO_MANY_REQUESTS,
            [(header::RETRY_AFTER, "30")],
            Json(serde_json::json!({ "detail": detail })),
        )
            .into_response()
    }
}
