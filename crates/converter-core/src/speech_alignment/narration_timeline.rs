//! The narration timeline of a finished chapter file: which source range every stretch of its
//! audio speaks. Each narrated segment carries a chunk anchor; when the segments become one
//! file, their anchors are replaced by a single timeline in the leading tag, timed by the audio
//! frames themselves. Clients read it instead of estimating the narrated position from the
//! chapter length, which drifts with every pause, narrated note and skipped passage and is
//! wrong from the first second when the audio starts in the middle of the chapter.
use super::chunk_anchor::{self, Anchor};
use super::sentence_marks::SentenceMark;
use super::NoteBinding;
use serde::{Deserialize, Serialize};

const OWNER: &[u8] = b"epubtomp3.narration-timeline\0";
const MAX_SPANS: usize = 20_000;

/// One stretch of audio and the source range it speaks.
#[derive(Clone, Debug, PartialEq, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct Span {
    /// Seconds from the start of the file.
    audio_start: f64,
    /// Seconds of audio, the pause after the speech included. Absent: to the end of the file.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    duration: Option<f64>,
    /// Unicode scalar range of the chapter text, as in a chunk anchor.
    source_offset: usize,
    source_length: usize,
    /// Sentence starts inside the stretch; their time counts from the start of the stretch.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    marks: Vec<SentenceMark>,
    /// A narrated footnote: the source range is the text spoken before it, which is held.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    note: Option<NoteBinding>,
}

impl Span {
    fn new(anchor: Anchor, audio_start: f64, duration: Option<f64>) -> Self {
        Self {
            audio_start,
            duration,
            source_offset: anchor.source_offset,
            source_length: anchor.source_length,
            marks: anchor.marks,
            note: anchor.note,
        }
    }

    fn is_valid(&self) -> bool {
        self.audio_start.is_finite()
            && self.audio_start >= 0.0
            && self
                .duration
                .is_none_or(|duration| duration.is_finite() && duration > 0.0)
            && self.source_length > 0
    }
}

/// Unknown fields are ignored so that older apps read newer tags.
#[derive(Deserialize, Serialize)]
struct Timeline {
    version: u32,
    spans: Vec<Span>,
}

/// Builds the timeline while the assembler walks the segments of a chapter file.
#[cfg(not(target_arch = "wasm32"))]
#[derive(Default)]
pub(crate) struct Collector {
    spans: Vec<Span>,
    /// The anchor of the segment being walked and the second its audio starts at.
    open: Option<(Anchor, f64)>,
}

#[cfg(not(target_arch = "wasm32"))]
impl Collector {
    /// A segment whose leading tag is `tag` starts at `seconds`.
    pub fn tag(&mut self, tag: &[u8], seconds: f64) {
        self.end(seconds);
        self.open = chunk_anchor::anchor_of(tag).map(|anchor| (anchor, seconds));
    }

    /// A duration header at `seconds`: after audio, it starts a segment that has no tag.
    pub fn header(&mut self, seconds: f64) {
        self.end(seconds);
    }

    pub fn finish(mut self, seconds: f64) -> Vec<Span> {
        self.end(seconds);
        self.spans
    }

    fn end(&mut self, seconds: f64) {
        if !self
            .open
            .as_ref()
            .is_some_and(|(_, start)| seconds > *start)
        {
            return;
        }
        let micros = |seconds: f64| (seconds * 1e6).round() / 1e6;
        if let Some((anchor, start)) = self.open.take() {
            self.spans.push(Span::new(
                anchor,
                micros(start),
                Some(micros(seconds - start)),
            ));
        }
    }
}

/// What the assembler found in the segments of one file.
#[cfg(not(target_arch = "wasm32"))]
#[derive(Default)]
pub(crate) struct Narration {
    pub passages: Vec<super::Passage>,
    pub timeline: Vec<Span>,
}

#[cfg(not(target_arch = "wasm32"))]
impl Narration {
    /// The leading tag of the assembled file: `leading` with this narration in place of the
    /// narration frames it had, which described the first segment only. Other metadata stays,
    /// and a tag with nothing to replace is returned as it is.
    pub fn merge_tag(&self, leading: Vec<u8>) -> Result<Vec<u8>, String> {
        use id3::{frame::Private, Tag, TagLike, Version};
        let stale = [chunk_anchor::OWNER, OWNER]
            .iter()
            .any(|owner| chunk_anchor::private_frame(&leading, owner).is_some());
        if self.passages.is_empty() && self.timeline.is_empty() && !stale {
            return Ok(leading);
        }
        let mut metadata = if leading.is_empty() {
            Tag::new()
        } else {
            Tag::read_from2(std::io::Cursor::new(&leading)).map_err(|error| error.to_string())?
        };
        let [alignment, anchor, timeline] = [super::OWNER, chunk_anchor::OWNER, OWNER]
            .map(|owner| String::from_utf8_lossy(&owner[..owner.len() - 1]).into_owned());
        for frame in metadata.remove("PRIV") {
            if !matches!(frame.content(), id3::Content::Private(value)
                if [&alignment, &anchor, &timeline].contains(&&value.owner_identifier))
            {
                metadata.add_frame(frame);
            }
        }
        if !self.passages.is_empty() {
            let json = serde_json::to_vec(&self.passages).map_err(|error| error.to_string())?;
            if json.len() > super::MAX_JSON {
                return Err("Speech alignment exceeds its budget".into());
            }
            metadata.add_frame(Private {
                owner_identifier: alignment,
                private_data: json,
            });
        }
        if !self.timeline.is_empty() && self.timeline.len() <= MAX_SPANS {
            let json = serde_json::to_vec(&Timeline {
                version: 1,
                spans: self.timeline.clone(),
            })
            .map_err(|error| error.to_string())?;
            // The audio stays valid without it; clients then estimate, as for older files.
            if json.len() <= super::MAX_JSON {
                metadata.add_frame(Private {
                    owner_identifier: timeline,
                    private_data: json,
                });
            }
        }
        let mut bytes = Vec::new();
        metadata
            .write_to(&mut bytes, Version::Id3v23)
            .map_err(|error| error.to_string())?;
        Ok(bytes)
    }
}

/// The validated timeline of a chapter file, as a JSON object. `tag` is the leading
/// ID3v2.3/2.4 tag of the file (bytes after the tag are ignored). A file made of a single
/// segment keeps that segment's chunk anchor, which then speaks for the whole file.
pub fn narration_timeline_json(tag: &[u8]) -> Option<String> {
    let mut spans = match chunk_anchor::private_frame(tag, OWNER) {
        Some(json) if json.len() <= super::MAX_JSON => {
            let timeline: Timeline = serde_json::from_slice(json).ok()?;
            (timeline.version == 1).then_some(timeline.spans)?
        }
        Some(_) => return None,
        None => vec![Span::new(chunk_anchor::anchor_of(tag)?, 0.0, None)],
    };
    let ordered = spans.windows(2).all(|pair| {
        pair[0]
            .duration
            .is_some_and(|duration| pair[0].audio_start + duration <= pair[1].audio_start + 0.001)
    });
    if spans.is_empty() || spans.len() > MAX_SPANS || !ordered || !spans.iter().all(Span::is_valid)
    {
        return None;
    }
    for span in &mut spans {
        if span.note.is_some()
            || !chunk_anchor::marks_are_valid(span.source_offset, span.source_length, &span.marks)
        {
            span.marks.clear();
        }
    }
    serde_json::to_string(&Timeline { version: 1, spans }).ok()
}

#[cfg(all(test, not(target_arch = "wasm32")))]
mod tests {
    use super::*;

    fn tagged(spans: &str) -> Vec<u8> {
        let narration = Narration {
            passages: Vec::new(),
            timeline: serde_json::from_str(spans).unwrap(),
        };
        narration.merge_tag(Vec::new()).unwrap()
    }

    #[test]
    fn a_written_timeline_reads_back_and_drops_unusable_marks() {
        let tag = tagged(
            r#"[{"audioStart":0.0,"duration":1.5,"sourceOffset":10,"sourceLength":20,
                 "marks":[{"sourceOffset":15,"audioStart":0.7},{"sourceOffset":90,"audioStart":0.9}]},
                {"audioStart":1.5,"duration":2.0,"sourceOffset":10,"sourceLength":20,
                 "note":{"number":"1","sourceStart":40,"sourceEnd":52}}]"#,
        );
        assert_eq!(
            narration_timeline_json(&tag).as_deref(),
            Some(concat!(
                r#"{"version":1,"spans":[{"audioStart":0.0,"duration":1.5,"sourceOffset":10,"#,
                r#""sourceLength":20},{"audioStart":1.5,"duration":2.0,"sourceOffset":10,"#,
                r#""sourceLength":20,"note":{"number":"1","sourceStart":40,"sourceEnd":52}}]}"#
            ))
        );
    }

    #[test]
    fn overlapping_or_empty_timelines_read_as_none() {
        assert_eq!(narration_timeline_json(b""), None);
        assert_eq!(narration_timeline_json(&tagged("[]")), None);
        let overlapping = r#"[{"audioStart":0.0,"duration":2.0,"sourceOffset":0,"sourceLength":5},
            {"audioStart":1.0,"duration":2.0,"sourceOffset":6,"sourceLength":5}]"#;
        assert_eq!(narration_timeline_json(&tagged(overlapping)), None);
        let open = r#"[{"audioStart":0.0,"sourceOffset":0,"sourceLength":5},
            {"audioStart":1.0,"duration":2.0,"sourceOffset":6,"sourceLength":5}]"#;
        assert_eq!(narration_timeline_json(&tagged(open)), None);
    }
}
