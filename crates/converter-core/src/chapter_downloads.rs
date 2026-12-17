//! Per-chapter download/conversion state of one book.
//!
//! Every surface that shows this state (reader contents, player contents, the
//! Conversions list) renders the same value. Clients keep one board per book and
//! change it only through [`ChapterDownloads::apply`].
use serde::{Deserialize, Serialize};
use std::collections::{BTreeMap, BTreeSet};

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(rename_all = "lowercase")]
pub enum ChapterPhase {
    Queued,
    Converting,
    Downloaded,
    Failed,
}

impl ChapterPhase {
    fn is_active(self) -> bool {
        matches!(self, Self::Queued | Self::Converting)
    }
}

#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
pub struct ChapterDownload {
    pub phase: ChapterPhase,
    /// Share of this chapter already converted, from 0 to 1.
    pub progress: f64,
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(tag = "type", rename_all = "lowercase")]
pub enum ChapterDownloadEvent {
    /// The listener asked for these chapters.
    Request {
        chapters: Vec<u32>,
    },
    Start {
        chapter: u32,
    },
    Progress {
        chapter: u32,
        ratio: f64,
    },
    /// The chapter audio is kept on the device.
    Complete {
        chapter: u32,
    },
    Fail {
        chapter: u32,
    },
    /// Drops everything not yet kept.
    Cancel,
    /// The kept audio on disk, which is authoritative for downloaded chapters.
    Kept {
        chapters: Vec<u32>,
    },
}

/// What a "download all" control shows.
#[derive(Debug, Clone, Copy, Default, PartialEq, Serialize)]
pub struct ChapterDownloadSummary {
    pub active: usize,
    pub downloaded: usize,
    pub failed: usize,
    /// Progress over every chapter in the board, from 0 to 1.
    pub progress: f64,
}

#[derive(Debug, Clone, Default, PartialEq, Serialize, Deserialize)]
pub struct ChapterDownloads {
    pub chapters: BTreeMap<u32, ChapterDownload>,
}

impl ChapterDownloads {
    pub fn apply(&mut self, event: ChapterDownloadEvent) {
        use ChapterDownloadEvent as Event;
        match event {
            Event::Request { chapters } => {
                for index in chapters {
                    let chapter = self.chapters.entry(index).or_insert(QUEUED);
                    if chapter.phase == ChapterPhase::Failed {
                        *chapter = QUEUED;
                    }
                }
            }
            Event::Start { chapter } => self.update_active(chapter, |chapter| {
                chapter.phase = ChapterPhase::Converting;
            }),
            Event::Progress { chapter, ratio } => self.update_active(chapter, |chapter| {
                chapter.phase = ChapterPhase::Converting;
                // `max` also discards a NaN ratio.
                chapter.progress = ratio.max(chapter.progress).min(1.0);
            }),
            // Audio that was kept exists even if the request was cancelled meanwhile.
            Event::Complete { chapter } => {
                self.chapters.insert(chapter, DOWNLOADED);
            }
            Event::Fail { chapter } => self.update_active(chapter, |chapter| {
                *chapter = ChapterDownload {
                    phase: ChapterPhase::Failed,
                    progress: 0.0,
                };
            }),
            Event::Cancel => self
                .chapters
                .retain(|_, chapter| !chapter.phase.is_active()),
            Event::Kept { chapters } => {
                self.chapters
                    .retain(|_, chapter| chapter.phase != ChapterPhase::Downloaded);
                for index in chapters {
                    self.chapters.insert(index, DOWNLOADED);
                }
            }
        }
    }

    pub fn summary(&self) -> ChapterDownloadSummary {
        let mut summary = ChapterDownloadSummary::default();
        for chapter in self.chapters.values() {
            match chapter.phase {
                ChapterPhase::Queued | ChapterPhase::Converting => summary.active += 1,
                ChapterPhase::Downloaded => summary.downloaded += 1,
                ChapterPhase::Failed => summary.failed += 1,
            }
            summary.progress += chapter.progress;
        }
        summary.progress /= self.chapters.len().max(1) as f64;
        summary
    }

    fn update_active(&mut self, index: u32, change: impl FnOnce(&mut ChapterDownload)) {
        if let Some(chapter) = self.chapters.get_mut(&index) {
            if chapter.phase.is_active() {
                change(chapter);
            }
        }
    }
}

const QUEUED: ChapterDownload = ChapterDownload {
    phase: ChapterPhase::Queued,
    progress: 0.0,
};
const DOWNLOADED: ChapterDownload = ChapterDownload {
    phase: ChapterPhase::Downloaded,
    progress: 1.0,
};

/// The chapters "download whole book" keeps on the device: every chapter of the
/// book, so those without audio are converted first. `None` when nothing was
/// converted yet, which leaves starting a conversion to the listener.
pub fn whole_book_chapters(total: Option<u32>, converted: &[u32]) -> Option<Vec<u32>> {
    if converted.is_empty() {
        return None;
    }
    let chapters: BTreeSet<u32> = (0..total.unwrap_or(0))
        .chain(converted.iter().copied())
        .collect();
    Some(chapters.into_iter().collect())
}

/// Whether audio made with the conversion options `a` is what the options `b` ask for.
/// Where the models live, a cache clear, a forced reprocess and the contract version change
/// how a run goes, not the audio it makes; voice, speed, language and punctuation do. Options
/// that are not JSON objects are only equal when identical.
pub fn same_audio_options(a: &str, b: &str) -> bool {
    const RUN_ONLY: [&str; 4] = [
        "models_root",
        "clear_cache",
        "force_reprocess",
        "contract_version",
    ];
    let audio = |text: &str| match serde_json::from_str::<serde_json::Value>(text) {
        Ok(serde_json::Value::Object(mut map)) => {
            for key in RUN_ONLY {
                map.remove(key);
            }
            Some(serde_json::Value::Object(map))
        }
        _ => None,
    };
    match (audio(a), audio(b)) {
        (Some(a), Some(b)) => a == b,
        _ => a == b,
    }
}

/// JSON in, JSON out: `{events:[..]}` is applied in order and the answer is
/// `{chapters, summary, wholeBook}`; `wholeBook: {total, converted}` asks for
/// [`whole_book_chapters`]; `sameAudio: {a, b}` is answered with `sameAudio: bool`
/// ([`same_audio_options`]).
pub fn chapter_downloads_json(request: &str) -> Result<String, serde_json::Error> {
    #[derive(Deserialize)]
    struct Request {
        events: Vec<ChapterDownloadEvent>,
        #[serde(default, rename = "wholeBook")]
        whole_book: Option<WholeBook>,
        #[serde(default, rename = "sameAudio")]
        same_audio: Option<SameAudio>,
    }
    #[derive(Deserialize)]
    struct SameAudio {
        a: String,
        b: String,
    }
    #[derive(Deserialize)]
    struct WholeBook {
        total: Option<u32>,
        converted: Vec<u32>,
    }
    let request = serde_json::from_str::<Request>(request)?;
    let whole_book = request
        .whole_book
        .and_then(|book| whole_book_chapters(book.total, &book.converted));
    let same_audio = request
        .same_audio
        .map(|pair| same_audio_options(&pair.a, &pair.b));
    let mut board = ChapterDownloads::default();
    for event in request.events {
        board.apply(event);
    }
    let mut reply = serde_json::json!({"chapters": board.chapters, "summary": board.summary()});
    // Only a whole-book request is answered with the field; other replies keep their shape.
    if let Some(chapters) = whole_book {
        reply["wholeBook"] = chapters.into();
    }
    if let Some(same) = same_audio {
        reply["sameAudio"] = same.into();
    }
    serde_json::to_string(&reply)
}

#[cfg(test)]
mod tests {
    use super::ChapterDownloadEvent::*;
    use super::*;

    fn phases(board: &ChapterDownloads) -> Vec<(u32, ChapterPhase, f64)> {
        board
            .chapters
            .iter()
            .map(|(index, chapter)| (*index, chapter.phase, chapter.progress))
            .collect()
    }

    #[test]
    fn a_requested_chapter_moves_from_queued_to_downloaded() {
        use ChapterPhase::*;
        let mut board = ChapterDownloads::default();
        board.apply(Request {
            chapters: vec![1, 0],
        });
        assert_eq!(phases(&board), [(0, Queued, 0.0), (1, Queued, 0.0)]);
        board.apply(Start { chapter: 0 });
        board.apply(Progress {
            chapter: 0,
            ratio: 0.5,
        });
        board.apply(Progress {
            chapter: 0,
            ratio: 0.25,
        });
        assert_eq!(phases(&board)[0], (0, Converting, 0.5));
        assert_eq!(
            board.summary(),
            ChapterDownloadSummary {
                active: 2,
                downloaded: 0,
                failed: 0,
                progress: 0.25
            }
        );
        board.apply(Complete { chapter: 0 });
        board.apply(Fail { chapter: 1 });
        assert_eq!(phases(&board), [(0, Downloaded, 1.0), (1, Failed, 0.0)]);
        board.apply(Request {
            chapters: vec![0, 1],
        });
        assert_eq!(phases(&board), [(0, Downloaded, 1.0), (1, Queued, 0.0)]);
    }

    #[test]
    fn cancelling_keeps_only_finished_chapters_and_ignores_late_progress() {
        let mut board = ChapterDownloads::default();
        board.apply(Request {
            chapters: vec![0, 1, 2],
        });
        board.apply(Complete { chapter: 0 });
        board.apply(Start { chapter: 1 });
        board.apply(Cancel);
        board.apply(Progress {
            chapter: 1,
            ratio: 0.9,
        });
        board.apply(Start { chapter: 2 });
        board.apply(Fail { chapter: 2 });
        assert_eq!(phases(&board), [(0, ChapterPhase::Downloaded, 1.0)]);
    }

    #[test]
    fn kept_audio_decides_what_is_downloaded() {
        use ChapterPhase::*;
        let mut board = ChapterDownloads::default();
        board.apply(Kept {
            chapters: vec![0, 3],
        });
        board.apply(Request { chapters: vec![4] });
        board.apply(Kept { chapters: vec![3] });
        assert_eq!(phases(&board), [(3, Downloaded, 1.0), (4, Queued, 0.0)]);
    }

    #[test]
    fn the_whole_book_includes_the_chapters_still_to_be_converted() {
        assert_eq!(whole_book_chapters(Some(3), &[1]), Some(vec![0, 1, 2]));
        assert_eq!(whole_book_chapters(None, &[2, 0]), Some(vec![0, 2]));
        assert_eq!(whole_book_chapters(Some(3), &[]), None);
        let reply = chapter_downloads_json(r#"{"events":[]}"#).unwrap();
        assert!(!reply.contains("wholeBook"), "{reply}");
    }

    #[test]
    fn options_that_only_change_how_a_run_goes_make_the_same_audio() {
        let listen =
            r#"{"tts_preferences":{"speed":1.0,"voice":"faber"},"models_root":"/data/tts-models"}"#;
        let manual = r#"{"tts_preferences":{"speed":1.0,"voice":"faber"},"clear_cache":true,"force_reprocess":true}"#;
        assert!(same_audio_options(listen, manual));
        let other_voice =
            r#"{"tts_preferences":{"speed":1.0,"voice":"edresson"},"models_root":"/x"}"#;
        let other_speed = r#"{"tts_preferences":{"speed":1.5,"voice":"faber"}}"#;
        let other_language = r#"{"tts_preferences":{"speed":1.0,"voice":"faber"},"language":"en"}"#;
        assert!(!same_audio_options(listen, other_voice));
        assert!(!same_audio_options(listen, other_speed));
        assert!(!same_audio_options(listen, other_language));
        assert!(same_audio_options("{\"v\":1}", "{\"v\":1}"));
        assert!(!same_audio_options("{\"v\":1}", "{\"v\":2}"));
        assert!(same_audio_options("not json", "not json"));
        let reply = chapter_downloads_json(&format!(
            r#"{{"events":[],"sameAudio":{{"a":{},"b":{}}}}}"#,
            serde_json::to_string(listen).unwrap(),
            serde_json::to_string(manual).unwrap()
        ))
        .unwrap();
        assert!(reply.contains(r#""sameAudio":true"#), "{reply}");
    }
}
