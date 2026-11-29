//! The client reader of the word timing embedded in an MP3. Unlike `from_tag`, which keeps
//! what it can for merging, this fails closed: missing or invalid metadata yields no timing.
use super::OWNER;
use serde::{Deserialize, Serialize};

const MAX_TAG: usize = 4 * 1024 * 1024 + 1024;
const MAX_ITEMS: usize = 20_000;

#[derive(Deserialize, Serialize)]
struct ReaderWord {
    location: usize,
    length: usize,
    start: f64,
    end: f64,
}

/// Unknown fields are ignored so that older apps read newer tags.
#[derive(Deserialize, Serialize)]
#[serde(rename_all = "camelCase")]
struct ReaderPassage {
    version: u32,
    text: String,
    words: Vec<ReaderWord>,
    audio_start: f64,
    #[serde(default, skip_serializing_if = "Option::is_none")]
    source_offset: Option<usize>,
    /// Passed through for clients that highlight narrated footnotes.
    #[serde(default, skip_serializing_if = "Option::is_none")]
    note: Option<serde_json::Value>,
}

/// The validated passages of a whole ID3v2.3/2.4 tag, as a JSON array.
pub fn speech_alignment_json(tag: &[u8]) -> Option<String> {
    if tag.len() < 10
        || tag.len() > MAX_TAG
        || &tag[..3] != b"ID3"
        || ![3, 4].contains(&tag[3])
        || tag[5] != 0
    {
        return None;
    }
    let end = 10 + syncsafe(&tag[6..10])?;
    if end > tag.len() {
        return None;
    }
    let mut cursor = 10;
    let mut decoded: Option<Vec<ReaderPassage>> = None;
    while cursor + 10 <= end {
        let length = &tag[cursor + 4..cursor + 8];
        let size = if tag[3] == 4 {
            syncsafe(length)?
        } else {
            u32::from_be_bytes(length.try_into().ok()?) as usize
        };
        if size > end - cursor - 10 {
            return None;
        }
        let payload = &tag[cursor + 10..cursor + 10 + size];
        if &tag[cursor..cursor + 4] == b"PRIV" && payload.starts_with(OWNER) {
            if tag[cursor + 8] != 0 || tag[cursor + 9] != 0 {
                return None;
            }
            decoded = serde_json::from_slice(&payload[OWNER.len()..]).ok();
        }
        cursor += 10 + size;
        if size == 0 {
            break;
        }
    }
    let passages = decoded?;
    let ordered = passages
        .windows(2)
        .all(|pair| pair[0].audio_start <= pair[1].audio_start);
    if passages.is_empty() || passages.len() > MAX_ITEMS || !passages.iter().all(valid) || !ordered
    {
        return None;
    }
    serde_json::to_string(&passages).ok()
}

fn syncsafe(bytes: &[u8]) -> Option<usize> {
    bytes.iter().try_fold(0usize, |size, byte| {
        (*byte < 128).then(|| size * 128 + usize::from(*byte))
    })
}

/// Word ranges are UTF-16 offsets that never split a surrogate pair.
fn valid(passage: &ReaderPassage) -> bool {
    if passage.version != 1
        || !passage.audio_start.is_finite()
        || passage.audio_start < 0.0
        || passage.words.is_empty()
        || passage.words.len() > MAX_ITEMS
    {
        return false;
    }
    let mut boundaries = vec![true];
    for character in passage.text.chars() {
        if character.len_utf16() == 2 {
            boundaries.push(false);
        }
        boundaries.push(true);
    }
    let boundary = |offset: usize| boundaries.get(offset) == Some(&true);
    passage.words.iter().all(|word| {
        word.length > 0
            && word.start.is_finite()
            && word.end.is_finite()
            && word.start >= 0.0
            && word.end > word.start
            && boundary(word.location)
            && word.location.checked_add(word.length).is_some_and(boundary)
    }) && passage.words.windows(2).all(|pair| {
        pair[0].end <= pair[1].start + 0.001
            && pair[0].location + pair[0].length <= pair[1].location
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tag(json: &str, version: u8) -> Vec<u8> {
        let payload = [OWNER, json.as_bytes()].concat();
        let safe = |n: usize| [21, 14, 7, 0].map(|shift| ((n >> shift) & 127) as u8);
        let mut frame = b"PRIV".to_vec();
        frame.extend(if version == 4 {
            safe(payload.len())
        } else {
            (payload.len() as u32).to_be_bytes()
        });
        frame.extend([0, 0]);
        frame.extend(payload);
        let mut result = vec![b'I', b'D', b'3', version, 0, 0];
        result.extend(safe(frame.len()));
        result.extend(frame);
        result
    }

    fn passage(words: &str) -> String {
        format!(r#"[{{"version":1,"text":"👋 hi","audioStart":8,"words":[{words}]}}]"#)
    }

    #[test]
    fn reads_both_tag_versions_and_ignores_unknown_fields() {
        let json = r#"[{"version":1,"text":"👋 hi","audioStart":8,"sourceOffset":42,"future":1,"words":[{"location":3,"length":2,"start":0.1,"end":0.3,"future":2}]}]"#;
        let read = speech_alignment_json(&tag(json, 3)).unwrap();
        assert_eq!(speech_alignment_json(&tag(json, 4)).unwrap(), read);
        let value: serde_json::Value = serde_json::from_str(&read).unwrap();
        assert_eq!(value[0]["sourceOffset"], 42);
        assert_eq!(value[0]["audioStart"], 8.0);
        assert_eq!(value[0]["words"][0]["location"], 3);
    }

    #[test]
    fn invalid_metadata_fails_closed() {
        for word in [
            r#"{"location":999,"length":1,"start":0,"end":1}"#,
            r#"{"location":0,"length":2,"start":2,"end":1}"#,
            r#"{"location":1,"length":1,"start":0,"end":1}"#,
        ] {
            assert!(
                speech_alignment_json(&tag(&passage(word), 3)).is_none(),
                "{word}"
            );
        }
        let good = tag(
            &passage(r#"{"location":3,"length":2,"start":0,"end":1}"#),
            3,
        );
        assert!(speech_alignment_json(&good).is_some());
        assert!(speech_alignment_json(&good[..good.len() - 1]).is_none());
        assert!(speech_alignment_json(&[]).is_none());
        assert!(speech_alignment_json(&tag("[]", 3)).is_none());
    }
}
