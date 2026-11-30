//! Where each later sentence of a synthesized chunk starts, for engines that predict phoneme
//! durations but measure no words. Offsets are rebased from synthesis text to source text.
use serde::{Deserialize, Serialize};

pub(crate) const MAX_MARKS: usize = 512;

/// One mark: a scalar offset (in the synthesized text, then in the chapter text) and the
/// time in the encoded stream where its audio starts.
#[derive(Debug, Clone, Copy, PartialEq, Serialize, Deserialize)]
#[serde(rename_all = "camelCase")]
pub(crate) struct SentenceMark {
    #[serde(alias = "textOffset")]
    pub source_offset: usize,
    pub audio_start: f64,
}

/// Scalar offsets where a sentence after the first one starts: the first character after
/// terminal punctuation, optional closing quotes or brackets, and whitespace.
pub(crate) fn sentence_starts(text: &str) -> Vec<usize> {
    let mut starts = Vec::new();
    let (mut ended, mut spaced) = (false, false);
    for (offset, c) in text.chars().enumerate() {
        if matches!(c, '.' | '!' | '?' | '…') {
            (ended, spaced) = (true, false);
        } else if ended && c.is_whitespace() {
            spaced = true;
        } else if !(ended && !spaced && matches!(c, '"' | '\'' | '”' | '’' | '»' | ')' | ']'))
        {
            if ended && spaced {
                starts.push(offset);
            }
            ended = false;
        }
    }
    starts
}

/// Moves marks from the synthesized text (after pronunciation rules) to the source slice by
/// sentence ordinal. Different sentence counts cannot be matched safely: no marks then.
pub(crate) fn rebase(
    marks: &[SentenceMark],
    rendered: &str,
    source: &str,
    source_offset: usize,
) -> Vec<SentenceMark> {
    let (from, to) = (sentence_starts(rendered), sentence_starts(source));
    if from.len() != to.len() {
        return Vec::new();
    }
    marks
        .iter()
        .filter_map(|mark| {
            let ordinal = from.binary_search(&mark.source_offset).ok()?;
            Some(SentenceMark {
                source_offset: source_offset + to[ordinal],
                audio_start: mark.audio_start,
            })
        })
        .collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn marks_move_to_the_source_by_sentence_or_not_at_all() {
        let source = "Sim. \"Não.\" Talvez 3.5 vezes… Fim";
        assert_eq!(sentence_starts(source), [5, 12, 30]);
        let mark = SentenceMark {
            source_offset: 5,
            audio_start: 1.0,
        };
        let moved = rebase(
            &[mark],
            "Sim. \"Nãum.\" Talvez três vezes… Fim",
            source,
            100,
        );
        assert_eq!(moved[0].source_offset, 105);
        assert!(rebase(&[mark], "Sim. Não", source, 0).is_empty());
    }
}
