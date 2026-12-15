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

/// What a contents row offers for one chapter's audio and how it describes it, so every client
/// draws the same control: download, wait while it prepares, retry after a failure, remove once kept.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum RowAction {
    Download,
    Working,
    Retry,
    Remove,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum RowSubtitle {
    Downloaded,
    Preparing,
    Failed,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
pub struct ChapterRow {
    pub action: RowAction,
    pub subtitle: Option<RowSubtitle>,
}

/// The row of a chapter that has no audio and nothing in progress.
pub const IDLE_ROW: ChapterRow = ChapterRow {
    action: RowAction::Download,
    subtitle: None,
};

impl ChapterAudioState {
    pub fn row(self) -> ChapterRow {
        match self {
            Self::Ready => ChapterRow {
                action: RowAction::Remove,
                subtitle: Some(RowSubtitle::Downloaded),
            },
            Self::Converting => ChapterRow {
                action: RowAction::Working,
                subtitle: Some(RowSubtitle::Preparing),
            },
            Self::Failed => ChapterRow {
                action: RowAction::Retry,
                subtitle: Some(RowSubtitle::Failed),
            },
        }
    }
}

/// What a Contents row shows for one chapter's kept audio on a native client.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum DownloadState {
    NotDownloaded,
    Preparing,
    WaitingForWifi,
    Failed,
    Downloaded,
}

/// Audio on the device wins: an older artifact state (a late conversion event, a failed retry)
/// never hides or blocks a downloaded chapter.
pub fn download_state(downloaded: bool, artifact: Option<&str>) -> DownloadState {
    match artifact {
        _ if downloaded => DownloadState::Downloaded,
        Some("generating") => DownloadState::Preparing,
        Some("waitingForWiFi") => DownloadState::WaitingForWifi,
        Some("failed") => DownloadState::Failed,
        _ => DownloadState::NotDownloaded,
    }
}

#[derive(Deserialize)]
struct DownloadRequest {
    downloaded: bool,
    #[serde(default)]
    artifact: Option<String>,
}

/// `{"downloaded":bool,"artifact":string?}` to `{"state":DownloadState}`.
pub fn chapter_download_state_json(request: &str) -> Result<String, serde_json::Error> {
    let request: DownloadRequest = serde_json::from_str(request)?;
    let state = download_state(request.downloaded, request.artifact.as_deref());
    Ok(serde_json::json!({ "state": state }).to_string())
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
#[serde(rename_all = "camelCase")]
pub struct BookAudioState {
    /// Chapters without an entry have no audio and nothing in progress.
    pub chapters: BTreeMap<u32, ChapterAudioState>,
    /// The row of each chapter in [`Self::chapters`]; any other chapter shows [`IDLE_ROW`].
    pub rows: BTreeMap<u32, ChapterRow>,
    pub idle_row: ChapterRow,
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
        rows: chapters
            .iter()
            .map(|(index, state)| (*index, state.row()))
            .collect(),
        idle_row: IDLE_ROW,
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

    /// The pre-row fields of the answer.
    fn core(mut answer: serde_json::Value) -> serde_json::Value {
        let answer = answer.as_object_mut().unwrap();
        answer.remove("rows");
        answer.remove("idleRow");
        answer.clone().into()
    }

    #[test]
    fn each_state_has_one_row_and_idle_chapters_offer_download() {
        let rows = state("running")["rows"].clone();
        assert_eq!(
            rows["0"],
            serde_json::json!({"action": "remove", "subtitle": "downloaded"})
        );
        assert_eq!(
            rows["1"],
            serde_json::json!({"action": "working", "subtitle": "preparing"})
        );
        assert_eq!(
            rows["2"],
            serde_json::json!({"action": "retry", "subtitle": "failed"})
        );
        assert!(rows.get("3").is_none());
        assert_eq!(
            state("running")["idleRow"],
            serde_json::json!({"action": "download", "subtitle": null})
        );
    }

    #[test]
    fn kept_audio_wins_over_an_older_artifact_state() {
        for artifact in [
            None,
            Some("generating"),
            Some("waitingForWiFi"),
            Some("failed"),
        ] {
            assert_eq!(download_state(true, artifact), DownloadState::Downloaded);
        }
        assert_eq!(
            chapter_download_state_json(r#"{"downloaded":false,"artifact":"waitingForWiFi"}"#)
                .unwrap(),
            r#"{"state":"waitingForWifi"}"#
        );
    }

    #[test]
    fn a_running_job_reports_each_chapter() {
        assert_eq!(
            core(state("running")),
            serde_json::json!({"chapters": {"0": "ready", "1": "converting", "2": "failed"},
                "ready": 1, "converting": true})
        );
    }

    #[test]
    fn nothing_converts_in_a_job_that_stopped() {
        for status in ["cancelled", "pending", "failed", "completed"] {
            assert_eq!(
                core(state(status)),
                serde_json::json!({"chapters": {"0": "ready", "2": "failed"},
                    "ready": 1, "converting": false}),
                "{status}"
            );
        }
    }
}
