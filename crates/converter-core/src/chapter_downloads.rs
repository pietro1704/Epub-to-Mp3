//! Per-chapter download/conversion state of one book.
//!
//! Every surface that shows this state (reader contents, player contents, the
//! Conversions list) renders the same value. Clients keep one board per book and
//! change it only through [`ChapterDownloads::apply`].
use serde::{Deserialize, Serialize};
use std::collections::BTreeMap;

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
    Request { chapters: Vec<u32> },
    Start { chapter: u32 },
    Progress { chapter: u32, ratio: f64 },
    /// The chapter audio is kept on the device.
    Complete { chapter: u32 },
    Fail { chapter: u32 },
    /// Drops everything not yet kept.
    Cancel,
    /// The kept audio on disk, which is authoritative for downloaded chapters.
    Kept { chapters: Vec<u32> },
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
    pub fn apply(&mut self, _event: ChapterDownloadEvent) {}

    pub fn summary(&self) -> ChapterDownloadSummary {
        ChapterDownloadSummary::default()
    }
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
        board.apply(Request { chapters: vec![1, 0] });
        assert_eq!(phases(&board), [(0, Queued, 0.0), (1, Queued, 0.0)]);
        board.apply(Start { chapter: 0 });
        board.apply(Progress { chapter: 0, ratio: 0.5 });
        board.apply(Progress { chapter: 0, ratio: 0.25 });
        assert_eq!(phases(&board)[0], (0, Converting, 0.5));
        assert_eq!(
            board.summary(),
            ChapterDownloadSummary { active: 2, downloaded: 0, failed: 0, progress: 0.25 }
        );
        board.apply(Complete { chapter: 0 });
        board.apply(Fail { chapter: 1 });
        assert_eq!(phases(&board), [(0, Downloaded, 1.0), (1, Failed, 0.0)]);
        board.apply(Request { chapters: vec![0, 1] });
        assert_eq!(phases(&board), [(0, Downloaded, 1.0), (1, Queued, 0.0)]);
    }

    #[test]
    fn cancelling_keeps_only_finished_chapters_and_ignores_late_progress() {
        let mut board = ChapterDownloads::default();
        board.apply(Request { chapters: vec![0, 1, 2] });
        board.apply(Complete { chapter: 0 });
        board.apply(Start { chapter: 1 });
        board.apply(Cancel);
        board.apply(Progress { chapter: 1, ratio: 0.9 });
        board.apply(Start { chapter: 2 });
        board.apply(Fail { chapter: 2 });
        assert_eq!(phases(&board), [(0, ChapterPhase::Downloaded, 1.0)]);
    }

    #[test]
    fn kept_audio_decides_what_is_downloaded() {
        use ChapterPhase::*;
        let mut board = ChapterDownloads::default();
        board.apply(Kept { chapters: vec![0, 3] });
        board.apply(Request { chapters: vec![4] });
        board.apply(Kept { chapters: vec![3] });
        assert_eq!(phases(&board), [(3, Downloaded, 1.0), (4, Queued, 0.0)]);
    }
}
