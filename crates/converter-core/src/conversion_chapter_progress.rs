//! The live per-chapter view of one conversion run, shared by every client: which chapters can
//! already be played and what the others are doing. Clients feed the run's chapter events and
//! render the answer; they keep no copy of this state.
use crate::chapter_audio_state::{ChapterAudioState, ChapterRow};
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Request {
    /// `running`, `completed`, `failed` or `cancelled`.
    status: String,
    chapters: Vec<ChapterInfo>,
    #[serde(default)]
    events: Vec<Event>,
}

#[derive(Deserialize)]
struct ChapterInfo {
    index: u32,
    #[serde(default)]
    title: String,
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Event {
    /// `started`, `completed` or `failed`.
    kind: String,
    index: u32,
    #[serde(default)]
    audio_path: Option<String>,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ChapterProgress {
    pub index: u32,
    pub title: String,
    /// `None` while the chapter has no audio and nothing in progress.
    pub state: Option<ChapterAudioState>,
    pub row: Option<ChapterRow>,
    pub audio_path: Option<String>,
    /// Ready chapters play while the conversion keeps running.
    pub playable: bool,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct RunProgress {
    pub chapters: Vec<ChapterProgress>,
    pub ready: usize,
    pub total: usize,
    pub converting: bool,
}

/// Folds the run's events (in order; a later event for a chapter wins) into the chapter list.
/// A stopped run keeps what finished and drops what was still converting.
pub fn conversion_chapter_progress_json(request_json: &str) -> Result<String, serde_json::Error> {
    let request: Request = serde_json::from_str(request_json)?;
    let converting = request.status == "running";
    let mut latest: BTreeMap<u32, (ChapterAudioState, Option<String>)> = BTreeMap::new();
    for event in request.events {
        let next = match event.kind.as_str() {
            "started" => match latest.get(&event.index) {
                Some((ChapterAudioState::Ready, _)) => continue,
                _ => (ChapterAudioState::Converting, None),
            },
            "completed" => match event.audio_path.filter(|path| !path.is_empty()) {
                Some(path) => (ChapterAudioState::Ready, Some(path)),
                None => continue,
            },
            "failed" => (ChapterAudioState::Failed, None),
            _ => continue,
        };
        latest.insert(event.index, next);
    }
    let chapters: Vec<ChapterProgress> = request
        .chapters
        .into_iter()
        .map(|info| {
            let entry = latest
                .remove(&info.index)
                .filter(|(state, _)| converting || *state != ChapterAudioState::Converting);
            let (state, audio_path) = match entry {
                Some((state, path)) => (Some(state), path),
                None => (None, None),
            };
            ChapterProgress {
                index: info.index,
                title: info.title,
                playable: state == Some(ChapterAudioState::Ready),
                row: state.map(ChapterAudioState::row),
                state,
                audio_path,
            }
        })
        .collect();
    let progress = RunProgress {
        ready: chapters.iter().filter(|chapter| chapter.playable).count(),
        total: chapters.len(),
        converting,
        chapters,
    };
    serde_json::to_string(&progress)
}

#[cfg(test)]
mod tests {
    use super::*;
    use serde_json::{json, Value};

    fn run(status: &str, events: Value) -> Value {
        let request = json!({"status": status, "chapters": [
            {"index": 0, "title": "One"}, {"index": 1, "title": "Two"},
            {"index": 2, "title": "Three"}, {"index": 3, "title": "Four"}],
            "events": events});
        serde_json::from_str(&conversion_chapter_progress_json(&request.to_string()).unwrap())
            .unwrap()
    }

    fn events() -> Value {
        json!([
            {"kind": "started", "index": 0},
            {"kind": "completed", "index": 0, "audioPath": "/a/1.mp3"},
            {"kind": "started", "index": 1},
            {"kind": "failed", "index": 2},
            {"kind": "started", "index": 3}
        ])
    }

    #[test]
    fn ready_chapters_play_while_the_run_keeps_converting() {
        let answer = run("running", events());
        let chapters = &answer["chapters"];
        assert_eq!(chapters[0]["state"], "ready");
        assert_eq!(chapters[0]["audioPath"], "/a/1.mp3");
        assert_eq!(chapters[0]["playable"], true);
        assert_eq!(chapters[1]["state"], "converting");
        assert_eq!(chapters[1]["playable"], false);
        assert_eq!(chapters[2]["state"], "failed");
        assert_eq!(chapters[2]["row"]["action"], "retry");
        assert_eq!(answer["ready"], 1);
        assert_eq!(answer["total"], 4);
        assert_eq!(answer["converting"], true);
    }

    #[test]
    fn a_chapter_without_events_has_no_state() {
        let answer = run("running", json!([]));
        assert!(answer["chapters"][0]["state"].is_null());
        assert_eq!(answer["chapters"][0]["playable"], false);
    }

    #[test]
    fn a_cancelled_run_keeps_finished_chapters_and_drops_converting_ones() {
        for status in ["cancelled", "failed"] {
            let answer = run(status, events());
            assert_eq!(answer["chapters"][0]["playable"], true, "{status}");
            assert!(answer["chapters"][1]["state"].is_null(), "{status}");
            assert!(answer["chapters"][3]["state"].is_null(), "{status}");
            assert_eq!(answer["chapters"][2]["state"], "failed");
            assert_eq!(answer["converting"], false);
        }
    }

    #[test]
    fn a_completion_without_audio_is_not_playable() {
        let answer = run("running", json!([{"kind": "completed", "index": 0}]));
        assert!(answer["chapters"][0]["state"].is_null());
    }

    #[test]
    fn a_retry_replaces_a_failure_and_a_late_start_never_unreadies() {
        let answer = run(
            "running",
            json!([
                {"kind": "failed", "index": 2},
                {"kind": "started", "index": 2},
                {"kind": "completed", "index": 2, "audioPath": "/a/3.mp3"},
                {"kind": "started", "index": 2}
            ]),
        );
        assert_eq!(answer["chapters"][2]["state"], "ready");
        assert_eq!(answer["chapters"][2]["audioPath"], "/a/3.mp3");
    }
}
