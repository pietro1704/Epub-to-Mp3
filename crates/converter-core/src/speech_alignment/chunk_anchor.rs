//! Where a narrated chunk is in the chapter text. Clients combine it with the chunk's own
//! audio duration to estimate the narrated position when the engine measures no words. Every
//! narrated segment carries it, streamed or not; a finished chapter file replaces the anchors
//! of its segments with one narration timeline (see `narration_timeline`).
use super::sentence_marks::{SentenceMark, MAX_MARKS};
use super::NoteBinding;
use serde::{Deserialize, Serialize};
use std::borrow::Cow;

pub(super) const OWNER: &[u8] = b"epubtomp3.chunk-anchor\0";
const MAX_TAG: usize = 4 * 1024 * 1024 + 2048;

#[derive(Clone, Debug, PartialEq, Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct Anchor {
    pub version: u32,
    /// Unicode scalar offset of the chunk in the chapter text.
    pub source_offset: usize,
    /// Unicode scalars of chapter text the chunk speaks.
    pub source_length: usize,
    /// Additive: where later sentences of the chunk start, when the engine predicts it.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    pub marks: Vec<SentenceMark>,
    /// Additive: the chunk is a narrated footnote, which has no text of its own at this point
    /// of the chapter. Its source range is the text spoken just before it, whose end (the
    /// reference) the narration holds while the note is read.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    pub note: Option<NoteBinding>,
}

impl Anchor {
    /// A chunk that speaks `source_length` scalars of chapter text from `source_offset`.
    #[cfg_attr(target_arch = "wasm32", allow(dead_code))]
    pub fn source(source_offset: usize, source_length: usize, marks: Vec<SentenceMark>) -> Self {
        Self {
            version: 1,
            source_offset,
            source_length,
            marks,
            note: None,
        }
    }

    /// A narrated footnote read right after the source range `held` (offset and length).
    #[cfg_attr(target_arch = "wasm32", allow(dead_code))]
    pub fn note(held: (usize, usize), note: NoteBinding) -> Self {
        Self {
            note: Some(note),
            ..Self::source(held.0, held.1, Vec::new())
        }
    }

    /// The anchor a client may trust: marks that are not usable are dropped.
    fn validated(mut self) -> Option<Self> {
        if self.note.is_some()
            || !marks_are_valid(self.source_offset, self.source_length, &self.marks)
        {
            self.marks.clear();
        }
        (self.version == 1 && self.source_length > 0).then_some(self)
    }
}

/// Inside the source range and strictly ascending in both text and time.
pub(super) fn marks_are_valid(offset: usize, length: usize, marks: &[SentenceMark]) -> bool {
    let end = offset.saturating_add(length);
    marks.len() <= MAX_MARKS
        && marks.iter().all(|mark| {
            (offset..end).contains(&mark.source_offset)
                && mark.audio_start.is_finite()
                && mark.audio_start >= 0.0
        })
        && marks.windows(2).all(|pair| {
            pair[0].source_offset < pair[1].source_offset
                && pair[0].audio_start < pair[1].audio_start
        })
}

/// Adds a private ID3 frame, which decoders and players skip, to one MP3 chunk. An existing
/// leading tag gains the frame; other audio formats and unusual tags are returned unchanged.
#[cfg_attr(target_arch = "wasm32", allow(dead_code))]
pub(crate) fn anchor_chunk<'a>(bytes: &'a [u8], anchor: &Anchor) -> Cow<'a, [u8]> {
    let unchanged = Cow::Borrowed(bytes);
    let Ok(json) = serde_json::to_vec(anchor) else {
        return unchanged;
    };
    let (version, frames, audio) = if bytes.starts_with(b"ID3") {
        let Some((version, frames, end)) = leading_frames(bytes) else {
            return unchanged;
        };
        (version, frames, &bytes[end..])
    } else if bytes.first() == Some(&0xff) {
        (3, &bytes[..0], bytes)
    } else {
        return unchanged;
    };
    let size = OWNER.len() + json.len();
    let length = if version == 4 {
        to_syncsafe(size)
    } else {
        (size as u32).to_be_bytes()
    };
    let mut added = b"PRIV".to_vec();
    added.extend(length);
    added.extend([0, 0]);
    added.extend_from_slice(OWNER);
    added.extend(json);
    let mut result = vec![b'I', b'D', b'3', version, 0, 0];
    result.extend(to_syncsafe(frames.len() + added.len()));
    result.extend_from_slice(frames);
    result.extend(added);
    result.extend_from_slice(audio);
    Cow::Owned(result)
}

/// The validated anchor of a whole ID3v2.3/2.4 tag, as a JSON object.
pub fn chunk_anchor_json(tag: &[u8]) -> Option<String> {
    if tag.len() > MAX_TAG {
        return None;
    }
    serde_json::to_string(&anchor_of(tag)?).ok()
}

/// The validated anchor of the leading tag of `bytes`.
pub(super) fn anchor_of(bytes: &[u8]) -> Option<Anchor> {
    serde_json::from_slice::<Anchor>(private_frame(bytes, OWNER)?)
        .ok()?
        .validated()
}

/// The data of the first private frame of `owner` in the leading tag of `bytes`.
pub(super) fn private_frame<'a>(bytes: &'a [u8], owner: &[u8]) -> Option<&'a [u8]> {
    let (version, frames, _) = leading_frames(bytes)?;
    let mut cursor = 0;
    while let Some((payload, next)) = frame(version, frames, cursor) {
        if let Some(data) = payload.strip_prefix(owner) {
            return Some(data);
        }
        cursor = next;
    }
    None
}

/// The leading tag's version, its frames without padding, and where the tag ends. Tags with
/// flags (unsynchronisation, extended header, footer) are not rewritten or read.
fn leading_frames(bytes: &[u8]) -> Option<(u8, &[u8], usize)> {
    if bytes.len() < 10 || &bytes[..3] != b"ID3" || ![3, 4].contains(&bytes[3]) || bytes[5] != 0 {
        return None;
    }
    let end = 10 + from_syncsafe(&bytes[6..10])?;
    let tag = bytes.get(10..end)?;
    let version = bytes[3];
    let mut used = 0;
    while let Some((_, next)) = frame(version, tag, used) {
        used = next;
    }
    Some((version, &tag[..used], end))
}

/// The PRIV payload (empty for other frames) at `cursor` and where the next frame starts.
fn frame(version: u8, frames: &[u8], cursor: usize) -> Option<(&[u8], usize)> {
    let header = frames.get(cursor..cursor.checked_add(10)?)?;
    if header[0] == 0 {
        return None;
    }
    let size = if version == 4 {
        from_syncsafe(&header[4..8])?
    } else {
        u32::from_be_bytes(header[4..8].try_into().ok()?) as usize
    };
    let next = (cursor + 10).checked_add(size)?;
    let payload = frames.get(cursor + 10..next)?;
    let private = &header[..4] == b"PRIV" && header[8..10] == [0, 0];
    Some((if private { payload } else { &[] }, next))
}

fn from_syncsafe(bytes: &[u8]) -> Option<usize> {
    bytes.iter().try_fold(0usize, |size, byte| {
        (*byte < 128).then(|| size * 128 + usize::from(*byte))
    })
}

fn to_syncsafe(size: usize) -> [u8; 4] {
    [21, 14, 7, 0].map(|shift| ((size >> shift) & 127) as u8)
}

#[cfg(test)]
mod tests {
    use super::*;

    const AUDIO: &[u8] = include_bytes!("../../../../tests/fixtures/audio/mono-24000-48k-info.mp3");
    const ANCHOR: &str = r#"{"version":1,"sourceOffset":42,"sourceLength":17}"#;

    fn leading_tag(bytes: &[u8]) -> &[u8] {
        let size = bytes[6..10]
            .iter()
            .fold(0usize, |n, b| n * 128 + usize::from(*b));
        &bytes[..10 + size]
    }

    fn samples(bytes: &[u8]) -> Vec<String> {
        let mut decoder = rusty_mp3::Mp3Decoder::new();
        decoder.push(bytes);
        decoder.flush();
        let mut frames = Vec::new();
        while let Ok(frame) = decoder.next_frame() {
            frames.push(format!("{:?}", frame.samples));
        }
        frames
    }

    #[test]
    fn an_anchored_chunk_decodes_to_the_same_audio() {
        let plain = crate::audio::strip_duration_header(AUDIO);
        let anchored = anchor_chunk(&plain, &Anchor::source(42, 17, Vec::new()));
        assert_eq!(
            chunk_anchor_json(leading_tag(&anchored)).as_deref(),
            Some(ANCHOR)
        );
        assert!(!samples(&plain).is_empty());
        assert_eq!(samples(&anchored), samples(&plain));
        assert_eq!(
            crate::pcm::mp3_duration_seconds(&anchored),
            crate::pcm::mp3_duration_seconds(&plain)
        );
    }

    #[test]
    fn an_anchor_keeps_the_measured_word_timing_of_the_same_tag() {
        let words = br#"[{"version":1,"text":"hello","words":[{"location":0,"length":5,"start":0.0,"end":0.1}],"audioStart":0.0}]"#;
        let passages: Vec<super::super::Passage> = serde_json::from_slice(words).unwrap();
        let mut measured = super::super::tag(&passages).unwrap();
        let timing = super::super::speech_alignment_json(&measured);
        measured.extend_from_slice(&crate::audio::strip_duration_header(AUDIO));
        let anchored = anchor_chunk(&measured, &Anchor::source(42, 17, Vec::new()));
        let tag = leading_tag(&anchored);
        assert_eq!(chunk_anchor_json(tag).as_deref(), Some(ANCHOR));
        assert!(timing.is_some());
        assert_eq!(super::super::speech_alignment_json(tag), timing);
        assert_eq!(super::super::from_tag(tag).len(), 1);
    }

    #[test]
    fn missing_or_invalid_anchors_read_as_none() {
        assert_eq!(chunk_anchor_json(b""), None);
        assert_eq!(chunk_anchor_json(AUDIO), None);
        let plain = crate::audio::strip_duration_header(AUDIO);
        let anchored = anchor_chunk(&plain, &Anchor::source(0, 0, Vec::new()));
        assert_eq!(chunk_anchor_json(&anchored), None);
    }
}
