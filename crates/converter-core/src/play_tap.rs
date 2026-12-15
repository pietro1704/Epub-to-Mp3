//! What a Play tap does (card SHARED-B14).
//!
//! Every client used to decide on its own whether a Play tap pauses, resumes, starts from the
//! page the listener sees or offers the start choice. The decision depends only on facts about
//! the player, the reader and the playable chapters, so it lives here and the clients only report
//! those facts and render the answer.
use serde::{Deserialize, Serialize};

use crate::playing_book::is_playing as is_playing_book;

/// Where the reader was when the narration was last chosen.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlaybackAnchor {
    #[serde(default)]
    pub book_id: Option<String>,
    pub chapter_index: i64,
    #[serde(default)]
    pub page_ratio: Option<f64>,
}

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlayTapRequest {
    pub is_playing: bool,
    /// False before any job snapshot exists: a tap just resumes.
    pub has_snapshot: bool,
    #[serde(default)]
    pub anchor: Option<PlaybackAnchor>,
    /// The book open in the reader, if any.
    #[serde(default)]
    pub reading_book_id: Option<String>,
    pub reader_chapter_index: i64,
    #[serde(default)]
    pub reader_page_ratio: Option<f64>,
    pub has_paused_playback_to_resume: bool,
    pub is_segment_mode: bool,
    pub has_player: bool,
    /// Index into the playable chapters, not the EPUB chapter index.
    pub current_chapter_index: i64,
    /// Whether the narration highlight is on the page the listener sees, when known.
    #[serde(default)]
    pub narration_on_visible_page: Option<bool>,
    /// EPUB zero-based indexes of the chapters that have audio, in queue order.
    #[serde(default)]
    pub playable_chapter_indexes: Vec<i64>,
}

#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub enum PlayTapDecision {
    Pause,
    Resume,
    StartFromReaderPage,
    OfferStartChoice,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
pub struct PlayTapAnswer {
    pub decision: PlayTapDecision,
}

/// The queue position of the last playable chapter at or before `epub_index` (exact match first);
/// `None` when the reader sits before every playable chapter.
pub fn playable_index(playable: &[i64], epub_index: i64) -> Option<usize> {
    playable
        .iter()
        .position(|index| *index == epub_index)
        .or_else(|| playable.iter().rposition(|index| *index <= epub_index))
}

fn reader_moved(request: &PlayTapRequest) -> bool {
    let Some(anchor) = &request.anchor else {
        return false;
    };
    if anchor.book_id != request.reading_book_id
        || anchor.chapter_index != request.reader_chapter_index
    {
        return true;
    }
    match (request.reader_page_ratio, anchor.page_ratio) {
        (Some(now), Some(before)) => (now - before).abs() > 0.001,
        (now, before) => now != before,
    }
}

pub fn decide(request: &PlayTapRequest) -> PlayTapDecision {
    if request.is_playing {
        return PlayTapDecision::Pause;
    }
    if !request.has_snapshot {
        return PlayTapDecision::Resume;
    }
    if let Some(book_id) = request
        .anchor
        .as_ref()
        .and_then(|anchor| anchor.book_id.as_deref())
    {
        if !is_playing_book(Some(book_id), request.reading_book_id.as_deref()) {
            return PlayTapDecision::Resume;
        }
    }
    // With audio to continue and a reader on screen, only the page decides.
    if request.has_paused_playback_to_resume || (request.is_segment_mode && request.has_player) {
        if let Some(on_page) = request.narration_on_visible_page {
            return if on_page {
                PlayTapDecision::Resume
            } else {
                PlayTapDecision::OfferStartChoice
            };
        }
    }
    if reader_moved(request) {
        return PlayTapDecision::OfferStartChoice;
    }
    if request.has_paused_playback_to_resume {
        return PlayTapDecision::Resume;
    }
    // Streaming: the queue is fed segment by segment and no chapter list exists, so the choice
    // dialog would have nothing to resolve; resume the live queue.
    if request.is_segment_mode && request.has_player {
        return PlayTapDecision::Resume;
    }
    // A reader before every playable chapter (a preface with no audio) is divergent too.
    let Some(reader) = playable_index(
        &request.playable_chapter_indexes,
        request.reader_chapter_index,
    ) else {
        return PlayTapDecision::OfferStartChoice;
    };
    // A concrete page anchor in the selected chapter is an explicit listener choice.
    if reader as i64 == request.current_chapter_index {
        return if request.reader_page_ratio.is_none() {
            PlayTapDecision::Resume
        } else {
            PlayTapDecision::StartFromReaderPage
        };
    }
    PlayTapDecision::OfferStartChoice
}

/// JSON form of [`decide`]: a [`PlayTapRequest`] in, `{"decision":"resume"}` out.
pub fn decide_json(request_json: &str) -> Result<String, serde_json::Error> {
    let request: PlayTapRequest = serde_json::from_str(request_json)?;
    serde_json::to_string(&PlayTapAnswer {
        decision: decide(&request),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn request() -> PlayTapRequest {
        PlayTapRequest {
            is_playing: false,
            has_snapshot: true,
            anchor: None,
            reading_book_id: Some("book".into()),
            reader_chapter_index: 2,
            reader_page_ratio: None,
            has_paused_playback_to_resume: false,
            is_segment_mode: false,
            has_player: false,
            current_chapter_index: 1,
            narration_on_visible_page: None,
            playable_chapter_indexes: vec![0, 2, 4],
        }
    }

    #[test]
    fn playing_pauses_and_no_snapshot_resumes() {
        assert_eq!(
            decide(&PlayTapRequest {
                is_playing: true,
                ..request()
            }),
            PlayTapDecision::Pause
        );
        assert_eq!(
            decide(&PlayTapRequest {
                has_snapshot: false,
                ..request()
            }),
            PlayTapDecision::Resume
        );
    }

    #[test]
    fn a_preface_without_audio_offers_the_choice() {
        let preface = PlayTapRequest {
            playable_chapter_indexes: vec![5, 6],
            reader_chapter_index: 0,
            ..request()
        };
        assert_eq!(decide(&preface), PlayTapDecision::OfferStartChoice);
    }

    #[test]
    fn an_unplayable_chapter_maps_to_the_previous_playable_one() {
        assert_eq!(playable_index(&[0, 2, 4], 3), Some(1));
        assert_eq!(playable_index(&[0, 2, 4], 4), Some(2));
        assert_eq!(playable_index(&[5], 0), None);
        let between = PlayTapRequest {
            reader_chapter_index: 3,
            ..request()
        };
        assert_eq!(decide(&between), PlayTapDecision::Resume);
    }

    #[test]
    fn a_page_in_the_selected_chapter_starts_from_the_page() {
        let page = PlayTapRequest {
            reader_page_ratio: Some(0.7),
            ..request()
        };
        assert_eq!(decide(&page), PlayTapDecision::StartFromReaderPage);
        let other = PlayTapRequest {
            current_chapter_index: 0,
            ..request()
        };
        assert_eq!(decide(&other), PlayTapDecision::OfferStartChoice);
    }

    #[test]
    fn an_anchor_from_another_book_resumes_and_a_moved_reader_offers_the_choice() {
        let anchor = |book: &str, chapter: i64, ratio: Option<f64>| {
            Some(PlaybackAnchor {
                book_id: Some(book.into()),
                chapter_index: chapter,
                page_ratio: ratio,
            })
        };
        let other_book = PlayTapRequest {
            anchor: anchor("other", 2, None),
            ..request()
        };
        assert_eq!(decide(&other_book), PlayTapDecision::Resume);
        let moved = PlayTapRequest {
            anchor: anchor("book", 0, None),
            ..request()
        };
        assert_eq!(decide(&moved), PlayTapDecision::OfferStartChoice);
        let moved_page = PlayTapRequest {
            anchor: anchor("book", 2, Some(0.1)),
            reader_page_ratio: Some(0.5),
            ..request()
        };
        assert_eq!(decide(&moved_page), PlayTapDecision::OfferStartChoice);
        let same = PlayTapRequest {
            anchor: anchor("book", 2, Some(0.5)),
            reader_page_ratio: Some(0.5004),
            ..request()
        };
        assert_eq!(decide(&same), PlayTapDecision::StartFromReaderPage);
    }

    #[test]
    fn the_visible_page_decides_when_audio_is_waiting() {
        let waiting = PlayTapRequest {
            has_paused_playback_to_resume: true,
            ..request()
        };
        assert_eq!(
            decide(&PlayTapRequest {
                narration_on_visible_page: Some(true),
                ..waiting.clone()
            }),
            PlayTapDecision::Resume
        );
        assert_eq!(
            decide(&PlayTapRequest {
                narration_on_visible_page: Some(false),
                ..waiting
            }),
            PlayTapDecision::OfferStartChoice
        );
        let streaming = PlayTapRequest {
            is_segment_mode: true,
            has_player: true,
            playable_chapter_indexes: vec![],
            ..request()
        };
        assert_eq!(decide(&streaming), PlayTapDecision::Resume);
    }

    #[test]
    fn json_answers_in_camel_case_and_rejects_bad_input() {
        let json = r#"{"isPlaying":true,"hasSnapshot":true,"readerChapterIndex":0,"hasPausedPlaybackToResume":false,"isSegmentMode":false,"hasPlayer":false,"currentChapterIndex":0}"#;
        assert_eq!(decide_json(json).unwrap(), r#"{"decision":"pause"}"#);
        assert!(decide_json("{").is_err());
    }
}
