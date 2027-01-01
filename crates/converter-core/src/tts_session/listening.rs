//! Portable listening intent and time-based prefetch policy. No provider branches.
use super::{FailureKind, TtsFailure, CONTRACT_VERSION};
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct ListeningPosition {
    pub version: u32,
    pub chapter_index: usize,
    /// Unicode scalar offset in the normalized source chapter, never an audio byte offset.
    pub text_offset: usize,
    /// Source text that starts at the requested position. Clients that measure `text_offset` on their own
    /// extraction of the book send it so the occurrence closest to that offset wins.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub anchor: Option<String>,
}

#[derive(Debug, Clone, Serialize, Deserialize)]
#[serde(deny_unknown_fields)]
pub struct PlaybackFeedback {
    #[serde(default)]
    pub generation: Option<u64>,
    pub version: u32,
    pub chapter_index: usize,
    pub remaining_audio_seconds: f64,
    pub playback_rate: f64,
}

#[derive(Debug, Clone)]
pub struct ListeningPlan {
    pub position: ListeningPosition,
    pub generation: u64,
    prefetch: bool,
    /// Chapters past the next one that may also be prepared, because the ones before them are short.
    short_ahead: usize,
    playback_rate: f64,
    prefix_generation_seconds: f64,
}

/// Narration speed used to tell how long a chapter plays from the length of its text.
const SPOKEN_CHARS_PER_SECOND: f64 = 15.0;
/// How many short chapters in a row are followed past the next chapter.
const MAXIMUM_SHORT_AHEAD: usize = 3;

impl ListeningPlan {
    pub fn new(position: ListeningPosition) -> Result<Self, TtsFailure> {
        if position.version != CONTRACT_VERSION {
            return Err(TtsFailure::new(
                FailureKind::InvalidSelection,
                "Unsupported listening contract",
            ));
        }
        Ok(Self {
            position,
            generation: 0,
            prefetch: false,
            short_ahead: 0,
            playback_rate: 1.0,
            prefix_generation_seconds: 30.0,
        })
    }

    pub fn move_to(&mut self, position: ListeningPosition) -> Result<bool, TtsFailure> {
        Self::new(position.clone())?;
        if self.position == position {
            return Ok(false);
        }
        // Playback reaching the prefetched chapter continues the work in flight;
        // keeping the generation stops it from being discarded and redone.
        let continues = self.prefetch
            && position.text_offset == 0
            && position.chapter_index == self.position.chapter_index.saturating_add(1);
        self.position = position;
        if !continues {
            self.generation = self.generation.wrapping_add(1);
            self.short_ahead = 0;
        }
        // Entering a short chapter keeps the chapters prepared past it.
        self.prefetch = continues && self.short_ahead > 0;
        self.short_ahead = self.short_ahead.saturating_sub(1);
        Ok(true)
    }

    pub fn feedback(&mut self, feedback: &PlaybackFeedback) -> Result<(), TtsFailure> {
        if feedback.version != CONTRACT_VERSION
            || !feedback.remaining_audio_seconds.is_finite()
            || feedback.remaining_audio_seconds < 0.0
            || !feedback.playback_rate.is_finite()
            || !(0.25..=4.0).contains(&feedback.playback_rate)
        {
            return Err(TtsFailure::new(
                FailureKind::InvalidSelection,
                "Invalid playback timing",
            ));
        }
        if feedback.chapter_index != self.position.chapter_index
            || feedback.generation != Some(self.generation)
        {
            return Err(TtsFailure::new(
                FailureKind::Replaced,
                "Feedback belongs to an old chapter",
            ));
        }
        self.playback_rate = feedback.playback_rate;
        // Once preparation starts, extending a duration estimate must not cancel it.
        self.prefetch |=
            feedback.remaining_audio_seconds / feedback.playback_rate <= self.lead_seconds();
        Ok(())
    }

    pub fn observe_generation(&mut self, seconds: f64, text_chars: usize) {
        if seconds.is_finite() && seconds > 0.0 && text_chars > 0 {
            // Predict the next short prefix, including session/model startup cost.
            self.prefix_generation_seconds =
                (seconds * 480.0 / text_chars as f64).clamp(0.1, 300.0);
        }
    }

    /// Wall time before a chapter ends at which the next one starts to be prepared.
    fn lead_seconds(&self) -> f64 {
        (self.prefix_generation_seconds * 1.5).max(5.0)
    }

    fn furthest_permitted(&self) -> usize {
        self.position
            .chapter_index
            .saturating_add(1)
            .saturating_add(self.short_ahead)
    }

    /// A chapter finished synthesis: `text_chars` is the length of its source text. When the furthest chapter
    /// being prepared plays for less than the prefetch lead (a part title, a dedication), waiting for playback
    /// to reach it would leave the chapter after it no time, so that one may start now.
    pub fn observe_chapter_ready(&mut self, chapter: usize, text_chars: usize) {
        let plays_for = text_chars as f64 / SPOKEN_CHARS_PER_SECOND / self.playback_rate;
        if self.prefetch
            && chapter == self.furthest_permitted()
            && self.short_ahead < MAXIMUM_SHORT_AHEAD
            && plays_for <= self.lead_seconds()
        {
            self.short_ahead += 1;
        }
    }

    pub fn permits(&self, chapter: usize) -> bool {
        chapter == self.position.chapter_index
            || (self.prefetch
                && chapter > self.position.chapter_index
                && chapter <= self.furthest_permitted())
    }

    pub fn remaining_text<'a>(
        &self,
        chapter: usize,
        text: &'a str,
    ) -> Result<(&'a str, usize), TtsFailure> {
        let offset = if chapter == self.position.chapter_index {
            self.position
                .anchor
                .as_deref()
                .and_then(|anchor| anchored_offset(text, anchor, self.position.text_offset))
                .unwrap_or(self.position.text_offset)
        } else {
            0
        };
        if !text.is_empty() && offset >= text.chars().count() {
            return Err(TtsFailure::new(
                FailureKind::InvalidSelection,
                "Listening offset must identify source text before chapter end",
            ));
        }
        let byte = text
            .char_indices()
            .nth(offset)
            .map(|(byte, _)| byte)
            .or_else(|| (offset == text.chars().count()).then_some(text.len()))
            .ok_or_else(|| {
                TtsFailure::new(
                    FailureKind::InvalidSelection,
                    "Listening offset exceeds source text",
                )
            })?;
        Ok((&text[byte..], offset))
    }
}

/// Scalar offset of the occurrence of `anchor` closest to `near`. Only letters and digits are compared:
/// whitespace and punctuation differ between extractions of the same book.
fn anchored_offset(text: &str, anchor: &str, near: usize) -> Option<usize> {
    let wanted: String = anchor.chars().filter(|c| c.is_alphanumeric()).collect();
    if wanted.is_empty() {
        return None;
    }
    let mut letters = String::new();
    let mut offsets = std::collections::BTreeMap::new();
    for (offset, c) in text.chars().enumerate() {
        if c.is_alphanumeric() {
            offsets.insert(letters.len(), offset);
            letters.push(c);
        }
    }
    letters
        .match_indices(&wanted)
        .filter_map(|(byte, _)| offsets.get(&byte).copied())
        .min_by_key(|offset| offset.abs_diff(near))
}

#[cfg(test)]
mod tests {
    use super::*;
    fn position(chapter_index: usize, text_offset: usize) -> ListeningPosition {
        ListeningPosition {
            version: 2,
            chapter_index,
            text_offset,
            anchor: None,
        }
    }
    #[test]
    fn advancing_into_the_prefetched_chapter_keeps_its_generation() {
        let mut plan = ListeningPlan::new(position(3, 0)).unwrap();
        plan.feedback(&PlaybackFeedback {
            generation: Some(0),
            version: 2,
            chapter_index: 3,
            remaining_audio_seconds: 1.0,
            playback_rate: 1.0,
        })
        .unwrap();
        assert!(plan.permits(4));
        // Playback reaching chapter 4 continues the work already in flight.
        assert!(plan.move_to(position(4, 0)).unwrap());
        assert_eq!(plan.generation, 0);
        assert!(plan.permits(4));
        assert!(!plan.permits(5));
        // Without a prefetch, or into the middle of a chapter, it is a seek.
        assert!(plan.move_to(position(5, 0)).unwrap());
        assert_eq!(plan.generation, 1);
    }
    #[test]
    fn a_short_prefetched_chapter_lets_the_one_after_it_start() {
        let mut plan = ListeningPlan::new(position(10, 0)).unwrap();
        let mut feedback = PlaybackFeedback {
            generation: Some(0),
            version: 2,
            chapter_index: 10,
            remaining_audio_seconds: 40.0,
            playback_rate: 1.5,
        };
        // Nothing is prepared ahead of the prefetch, however short the text.
        plan.observe_chapter_ready(11, 40);
        assert!(!plan.permits(11));
        plan.feedback(&feedback).unwrap();
        assert!(plan.permits(11));
        assert!(!plan.permits(12));
        // Chapter 11 is a part title: it plays for about 3 s, so chapter 12 cannot wait for it to start.
        plan.observe_chapter_ready(11, 40);
        assert!(plan.permits(12));
        assert!(!plan.permits(13));
        // Chapter 12 is a full chapter: nothing further is prepared.
        plan.observe_chapter_ready(12, 20_000);
        assert!(!plan.permits(13));
        // Playback reaching the short chapter continues the work in flight on both.
        assert!(plan.move_to(position(11, 0)).unwrap());
        assert_eq!(plan.generation, 0);
        assert!(plan.permits(11));
        assert!(plan.permits(12));
        assert!(!plan.permits(13));
        assert!(plan.move_to(position(12, 0)).unwrap());
        assert_eq!(plan.generation, 0);
        assert!(plan.permits(12));
        assert!(!plan.permits(13));
        // A seek starts over: one chapter ahead again, and only after its own feedback.
        assert!(plan.move_to(position(30, 0)).unwrap());
        assert_eq!(plan.generation, 1);
        plan.observe_chapter_ready(31, 40);
        assert!(!plan.permits(31));
        feedback.generation = Some(1);
        feedback.chapter_index = 30;
        plan.feedback(&feedback).unwrap();
        assert!(plan.permits(31));
        assert!(!plan.permits(32));
        // A run of short chapters is followed only a few chapters deep.
        for chapter in 31..40 {
            plan.observe_chapter_ready(chapter, 40);
        }
        assert!(plan.permits(34));
        assert!(!plan.permits(35));
    }
    #[test]
    fn chapter_only_then_prefetch_follows_audio_time_rate_and_measured_generation() {
        let mut plan = ListeningPlan::new(position(3, 0)).unwrap();
        assert!(plan.permits(3));
        assert!(!plan.permits(4));
        plan.observe_generation(8.0, 480);
        let mut feedback = PlaybackFeedback {
            generation: Some(0),
            version: 2,
            chapter_index: 3,
            remaining_audio_seconds: 20.0,
            playback_rate: 1.0,
        };
        plan.feedback(&feedback).unwrap();
        assert!(!plan.permits(4));
        feedback.playback_rate = 2.0;
        plan.feedback(&feedback).unwrap();
        assert!(plan.permits(4));
        assert!(!plan.permits(5));
    }
    #[test]
    fn seek_retires_generation_and_old_feedback_without_losing_unicode_range() {
        let mut plan = ListeningPlan::new(position(1, 2)).unwrap();
        assert_eq!(plan.remaining_text(1, "á🙂texto").unwrap(), ("texto", 2));
        let generation = plan.generation;
        assert!(plan.move_to(position(1, 3)).unwrap());
        assert_ne!(plan.generation, generation);
        assert!(plan.move_to(position(2, 0)).unwrap());
        assert!(!plan.permits(1));
        assert_eq!(
            plan.feedback(&PlaybackFeedback {
                generation: Some(0),
                version: 2,
                chapter_index: 1,
                remaining_audio_seconds: 0.0,
                playback_rate: 1.0
            })
            .unwrap_err()
            .kind,
            FailureKind::Replaced
        );
        assert!(plan.remaining_text(2, "abc").is_ok());
    }
    #[test]
    fn malformed_timing_and_out_of_range_offsets_fail_closed() {
        let mut plan = ListeningPlan::new(position(0, 9)).unwrap();
        assert!(plan.remaining_text(0, "á🙂").is_err());
        let eof = ListeningPlan::new(position(0, 2)).unwrap();
        assert!(eof.remaining_text(0, "á🙂").is_err());
        assert_eq!(
            ListeningPlan::new(position(0, 1))
                .unwrap()
                .remaining_text(0, "á🙂")
                .unwrap(),
            ("🙂", 1)
        );
        for seconds in [f64::NAN, f64::INFINITY, -1.0] {
            assert!(plan
                .feedback(&PlaybackFeedback {
                    generation: Some(0),
                    version: 2,
                    chapter_index: 0,
                    remaining_audio_seconds: seconds,
                    playback_rate: 1.0
                })
                .is_err());
        }
        assert!(!plan.permits(1));
    }
}

#[cfg(test)]
mod anchor_tests {
    use super::*;

    /// The app measures the offset on its own extraction of the book, so the
    /// selected words decide where narration starts.
    #[test]
    fn a_text_anchor_corrects_an_offset_measured_on_another_extraction() {
        let text = "Intro line.\nFirst lantern glowed.\nA lantern\u{2019}s   light waited.";
        let position: ListeningPosition = serde_json::from_str(
            r#"{"version":2,"chapter_index":0,"text_offset":20,"anchor":"lantern's light waited"}"#,
        )
        .expect("a listening position may carry the selected text");
        let plan = ListeningPlan::new(position).unwrap();
        let (remaining, offset) = plan.remaining_text(0, text).unwrap();
        assert_eq!(remaining, "lantern\u{2019}s   light waited.");
        assert_eq!(offset, text.chars().count() - remaining.chars().count());
    }
}
