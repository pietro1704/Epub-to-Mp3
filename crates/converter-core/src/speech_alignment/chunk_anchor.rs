//! Where a streamed playback chunk starts in the chapter text. Clients combine it with the
//! chunk's own audio duration to estimate the narrated position when the engine measures no
//! words. It is added to the streamed copy only: cached segments and chapter files never carry it.
use super::sentence_marks::{SentenceMark, MAX_MARKS};
use serde::{Deserialize, Serialize};
use std::borrow::Cow;

const OWNER: &[u8] = b"epubtomp3.chunk-anchor\0";
const MAX_TAG: usize = 4 * 1024 * 1024 + 2048;

#[derive(Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
struct Anchor {
    version: u32,
    /// Unicode scalar offset of the chunk in the chapter text.
    source_offset: usize,
    /// Unicode scalars of chapter text the chunk speaks.
    source_length: usize,
    /// Additive: where later sentences of the chunk start, when the engine predicts it.
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    marks: Vec<SentenceMark>,
}

impl Anchor {
    /// Inside the chunk and strictly ascending in both text and time.
    fn marks_are_valid(&self) -> bool {
        let end = self.source_offset.saturating_add(self.source_length);
        self.marks.len() <= MAX_MARKS
            && self.marks.iter().all(|mark| {
                (self.source_offset..end).contains(&mark.source_offset)
                    && mark.audio_start.is_finite()
                    && mark.audio_start >= 0.0
            })
            && self.marks.windows(2).all(|pair| {
                pair[0].source_offset < pair[1].source_offset
                    && pair[0].audio_start < pair[1].audio_start
            })
    }
}

/// Adds a private ID3 frame, which decoders and players skip, to one MP3 chunk. An existing
/// leading tag gains the frame; other audio formats and unusual tags are returned unchanged.
#[cfg_attr(target_arch = "wasm32", allow(dead_code))]
pub(crate) fn anchor_chunk<'a>(
    bytes: &'a [u8],
    source_offset: usize,
    source_length: usize,
    marks: &[SentenceMark],
) -> Cow<'a, [u8]> {
    let unchanged = Cow::Borrowed(bytes);
    let anchor = Anchor {
        version: 1,
        source_offset,
        source_length,
        marks: marks.to_vec(),
    };
    let Ok(json) = serde_json::to_vec(&anchor) else {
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
    let (version, frames, _) = leading_frames(tag)?;
    let mut cursor = 0;
    while let Some((payload, next)) = frame(version, frames, cursor) {
        if let Some(json) = payload.strip_prefix(OWNER) {
            let mut anchor: Anchor = serde_json::from_slice(json).ok()?;
            if !anchor.marks_are_valid() {
                anchor.marks.clear();
            }
            return (anchor.version == 1 && anchor.source_length > 0)
                .then(|| serde_json::to_string(&anchor).ok())
                .flatten();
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
        let anchored = anchor_chunk(&plain, 42, 17, &[]);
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
        let anchored = anchor_chunk(&measured, 42, 17, &[]);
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
        let anchored = anchor_chunk(&plain, 0, 0, &[]);
        assert_eq!(chunk_anchor_json(&anchored), None);
    }
}
