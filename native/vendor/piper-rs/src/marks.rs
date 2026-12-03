//! Sentence onsets from the voice's own per-phoneme durations.

// The phonemizer's abbreviation rule, shared by path so wasm and core need no espeak-rs.
#[path = "../../espeak-rs/src/abbreviation.rs"]
pub(crate) mod abbreviation;

use std::path::Path;

/// The VITS node holding frames per input id. Voices exported without it get no marks.
const DURATIONS: &str = "/Ceil_output_0";

/// The model bytes with the duration node also listed as a graph output. Protobuf merges a
/// repeated singular `graph` field, so appending one that lists only an output adds it.
/// This copy lives in memory: the voice file is only read.
pub(crate) fn with_duration_output(mut model: Vec<u8>) -> Vec<u8> {
    fn field(tag: u8, body: &[u8]) -> Vec<u8> {
        [&[tag, body.len() as u8], body].concat()
    }
    // ValueInfoProto { name, type { tensor_type { elem_type: float } } }
    let value = [
        field(0x0a, DURATIONS.as_bytes()),
        field(0x12, &field(0x0a, &[0x08, 0x01])),
    ]
    .concat();
    model.extend(field(0x3a, &field(0x62, &value)));
    model
}

/// Whether the loaded bytes can be asked for durations. Checked before patching because
/// a graph output naming a missing node fails to load.
pub(crate) fn has_duration_node(model: &[u8]) -> bool {
    let name = DURATIONS.as_bytes();
    model.windows(name.len()).any(|window| window == name)
}

pub(crate) fn read_model(path: &Path) -> std::io::Result<Vec<u8>> {
    std::fs::read(path)
}

fn is_terminal(c: char) -> bool {
    matches!(c, '.' | '!' | '?' | '…')
}

/// `(offset, punctuation, relative position)` of each sentence after the first: the first
/// character after terminal punctuation, closers and whitespace. `converter-core` rebases
/// these offsets with the same rule.
fn text_starts(text: &str) -> Vec<(usize, char, f64)> {
    let length = text.chars().count().max(1) as f64;
    let mut starts = Vec::new();
    let (mut ended, mut spaced) = (None, false);
    for (offset, (byte, c)) in text.char_indices().enumerate() {
        if is_terminal(c) {
            (ended, spaced) = (Some((c, byte)), false);
        } else if ended.is_some() && c.is_whitespace() {
            spaced = true;
        } else if !(ended.is_some() && !spaced && "\"'”’»)]".contains(c)) {
            if let (Some((mark, stop)), true) = (ended, spaced) {
                // The phonemizer does not end a sentence at "Sr." before a name.
                let abbreviation = mark == '.'
                    && abbreviation::continues_after_full_stop(&text[..=stop], &text[byte..]);
                if !abbreviation {
                    starts.push((offset, mark, offset as f64 / length));
                }
            }
            ended = None;
        }
    }
    starts
}

/// `(mapped symbol index, punctuation, relative position)` of each later sentence onset.
fn phoneme_starts(symbols: &[char]) -> Vec<(usize, char, f64)> {
    let length = symbols.len().max(1) as f64;
    let mut starts = Vec::new();
    let mut ended = None;
    for (index, &c) in symbols.iter().enumerate() {
        if is_terminal(c) {
            ended = Some(c);
        } else if ended.is_some() && c.is_alphabetic() {
            let mark = ended.take().expect("terminal punctuation");
            starts.push((index, mark, index as f64 / length));
        }
    }
    starts
}

/// Text offsets and audio seconds of later sentences. `durations` holds frames per input id
/// and `positions[i]` is the input id of `symbols[i]`; silence inserted between chunks is a
/// duration entry no symbol points at, so later sentences move by it. Counts that disagree
/// between text and phonemes (decimals, ellipses) match only the same punctuation at a close
/// position.
pub(crate) fn marks_at(
    text: &str,
    symbols: &[char],
    positions: &[usize],
    durations: &[f32],
    samples: usize,
    sample_rate: u32,
) -> Vec<(usize, f64)> {
    let frames: usize = durations.iter().map(|frames| *frames as usize).sum();
    if frames == 0 || samples % frames != 0 || sample_rate == 0 {
        return Vec::new();
    }
    let hop = samples / frames;
    let (from, to) = (text_starts(text), phoneme_starts(symbols));
    let same = from.len() == to.len() && from.iter().zip(&to).all(|(a, b)| a.1 == b.1);
    let mut next = 0;
    let mut marks = Vec::new();
    for (ordinal, &(offset, mark, position)) in from.iter().enumerate() {
        let found = if same {
            Some(ordinal)
        } else {
            (next..to.len())
                .filter(|&at| to[at].1 == mark && (to[at].2 - position).abs() < 0.04)
                .min_by(|&a, &b| {
                    (to[a].2 - position)
                        .abs()
                        .total_cmp(&(to[b].2 - position).abs())
                })
        };
        if let Some(at) = found {
            next = at + 1;
            let before: usize = durations[..positions[to[at].0]]
                .iter()
                .map(|frames| *frames as usize)
                .sum();
            marks.push((offset, (before * hop) as f64 / f64::from(sample_rate)));
        }
    }
    marks
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn an_abbreviation_before_a_name_starts_no_sentence() {
        let starts = text_starts("O Sr. Silva saiu. Depois voltou. Dra. Lima ficou.");
        assert_eq!(
            starts
                .iter()
                .map(|(offset, ..)| *offset)
                .collect::<Vec<_>>(),
            [18, 33]
        );
    }
}
