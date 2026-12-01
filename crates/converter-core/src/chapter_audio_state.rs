//! The one reading of a conversion record's per-chapter audio state, shared by every client view.
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "lowercase")]
pub enum ChapterAudioState {
    Ready,
    Converting,
    Failed,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Chapter {
    index: u32,
    #[serde(default)]
    status: String,
    #[serde(default)]
    output_path: Option<String>,
}

#[derive(Deserialize)]
struct Job {
    status: String,
    chapters: Vec<Chapter>,
}

#[derive(Debug, PartialEq, Serialize)]
pub struct BookAudioState {
    /// Chapters without an entry have no audio and nothing in progress.
    pub chapters: BTreeMap<u32, ChapterAudioState>,
    pub ready: usize,
    pub converting: bool,
}

/// Reads a persisted conversion record (`status` and `chapters[]` with `index`, `status` and
/// `outputPath`).
pub fn chapter_audio_state_json(job_json: &str) -> Result<String, serde_json::Error> {
    serde_json::to_string(&book_audio_state(serde_json::from_str(job_json)?))
}

fn book_audio_state(job: Job) -> BookAudioState {
    // A cancelled or suspended job leaves its chapter recorded as running.
    let converting = job.status == "running";
    let chapters: BTreeMap<_, _> = job
        .chapters
        .into_iter()
        .filter_map(|chapter| {
            let state = match chapter.status.as_str() {
                "completed" if chapter.output_path.is_some_and(|path| !path.is_empty()) => {
                    ChapterAudioState::Ready
                }
                "running" if converting => ChapterAudioState::Converting,
                "failed" => ChapterAudioState::Failed,
                _ => return None,
            };
            Some((chapter.index, state))
        })
        .collect();
    BookAudioState {
        ready: chapters
            .values()
            .filter(|state| **state == ChapterAudioState::Ready)
            .count(),
        converting,
        chapters,
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    fn state(status: &str) -> serde_json::Value {
        let job = serde_json::json!({"status": status, "chapters": [
            {"index": 0, "status": "completed", "outputPath": "/a/1.mp3"},
            {"index": 1, "status": "running"},
            {"index": 2, "status": "failed"},
            {"index": 3, "status": "completed"},
            {"index": 4, "status": "pending"},
        ]});
        serde_json::from_str(&chapter_audio_state_json(&job.to_string()).unwrap()).unwrap()
    }

    #[test]
    fn a_running_job_reports_each_chapter() {
        assert_eq!(
            state("running"),
            serde_json::json!({"chapters": {"0": "ready", "1": "converting", "2": "failed"},
                "ready": 1, "converting": true})
        );
    }

    #[test]
    fn nothing_converts_in_a_job_that_stopped() {
        for status in ["cancelled", "pending", "failed", "completed"] {
            assert_eq!(
                state(status),
                serde_json::json!({"chapters": {"0": "ready", "2": "failed"},
                    "ready": 1, "converting": false}),
                "{status}"
            );
        }
    }
}
