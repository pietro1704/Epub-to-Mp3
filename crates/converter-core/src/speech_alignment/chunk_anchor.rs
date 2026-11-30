//! Where a streamed playback chunk starts in the chapter text. Clients combine it with the
//! chunk's own audio duration to estimate the narrated position when the engine measures no
//! words. It is added to the streamed copy only: cached segments and chapter files never carry it.
use std::borrow::Cow;

pub(crate) fn anchor_chunk(
    bytes: &[u8],
    _source_offset: usize,
    _source_length: usize,
) -> Cow<'_, [u8]> {
    Cow::Borrowed(bytes)
}

/// The validated anchor of a whole ID3v2.3/2.4 tag, as a JSON object.
pub fn chunk_anchor_json(_tag: &[u8]) -> Option<String> {
    None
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
        let anchored = anchor_chunk(&plain, 42, 17);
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
        let anchored = anchor_chunk(&measured, 42, 17);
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
        let anchored = anchor_chunk(&plain, 0, 0);
        assert_eq!(chunk_anchor_json(&anchored), None);
    }
}
