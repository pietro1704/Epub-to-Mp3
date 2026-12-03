//! Silence after punctuation, like the `phoneme_silence` of Piper's C++ runtime: the phoneme
//! sequence is split after selected punctuation phonemes, each piece is synthesized on its own
//! and digital silence is inserted between the pieces.
//!
//! Only punctuation phonemes that the phonemizer restored from real text punctuation can
//! split: eSpeak clause limits and wrapped lines never produce one, so they stay unbroken.
//! The punctuation phonemes themselves stay in the stream, which keeps the model's
//! intonation for `?` and `!`.
use std::ops::Range;

/// Extra silence after punctuation, on top of the voice's own prosody.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
pub struct PunctuationPauses {
    /// After `,` `;` `:`.
    pub clause_ms: u32,
    /// After `.` `!` `?` that has more speech after it.
    pub sentence_ms: u32,
    /// After `…` (from "..." or "…"), which the voice cannot pronounce or phonemize.
    pub ellipsis_ms: u32,
}

impl PunctuationPauses {
    /// Product default: audible emphasis without slowing the narration unnaturally.
    pub const DEFAULT: Self = Self {
        clause_ms: 150,
        sentence_ms: 300,
        ellipsis_ms: 450,
    };
    pub const NONE: Self = Self {
        clause_ms: 0,
        sentence_ms: 0,
        ellipsis_ms: 0,
    };

    fn after(self, phoneme: char) -> Option<u32> {
        match phoneme {
            ',' | ';' | ':' => Some(self.clause_ms),
            '.' | '!' | '?' => Some(self.sentence_ms),
            '…' => Some(self.ellipsis_ms),
            _ => None,
        }
    }
}

impl Default for PunctuationPauses {
    fn default() -> Self {
        Self::DEFAULT
    }
}

/// A run of phoneme tokens synthesized together, then `silence_ms` of silence.
#[derive(Debug, PartialEq, Eq)]
pub(crate) struct Chunk {
    pub tokens: Range<usize>,
    pub silence_ms: u32,
}

/// Splits `tokens` after each punctuation run that is followed by more speech. A run of
/// punctuation (`?!`, `...`) takes the longest of its pauses; spaces after it start no chunk.
/// No silence follows the last chunk: structural pauses belong to the caller.
pub(crate) fn plan(tokens: &[(char, i64)], pauses: PunctuationPauses) -> Vec<Chunk> {
    let mut chunks = Vec::new();
    let (mut start, mut index) = (0, 0);
    let mut spoken = false;
    while index < tokens.len() {
        let symbol = tokens[index].0;
        let Some(first) = pauses.after(symbol) else {
            spoken |= symbol != ' ';
            index += 1;
            continue;
        };
        let mut silence_ms = first;
        let mut end = index + 1;
        while let Some(ms) = tokens
            .get(end)
            .and_then(|(symbol, _)| pauses.after(*symbol))
        {
            silence_ms = silence_ms.max(ms);
            end += 1;
        }
        let mut next = end;
        while tokens.get(next).is_some_and(|(symbol, _)| *symbol == ' ') {
            next += 1;
        }
        if silence_ms > 0 && spoken && next < tokens.len() {
            chunks.push(Chunk {
                tokens: start..end,
                silence_ms,
            });
            (start, spoken) = (next, false);
        }
        index = next.max(end);
    }
    chunks.push(Chunk {
        tokens: start..tokens.len(),
        silence_ms: 0,
    });
    chunks
}

#[cfg(test)]
mod tests {
    use super::*;

    fn tokens(text: &str) -> Vec<(char, i64)> {
        text.chars().map(|symbol| (symbol, 1)).collect()
    }

    fn split(text: &str, pauses: PunctuationPauses) -> Vec<(String, u32)> {
        let tokens = tokens(text);
        plan(&tokens, pauses)
            .into_iter()
            .map(|chunk| {
                let piece = tokens[chunk.tokens].iter().map(|(c, _)| *c).collect();
                (piece, chunk.silence_ms)
            })
            .collect()
    }

    #[test]
    fn comma_and_sentence_ends_split_with_their_own_silence() {
        assert_eq!(
            split("ab, cd. ef? gh", PunctuationPauses::DEFAULT),
            [
                ("ab,".to_owned(), 150),
                ("cd.".to_owned(), 300),
                ("ef?".to_owned(), 300),
                ("gh".to_owned(), 0),
            ]
        );
    }

    #[test]
    fn nothing_follows_the_last_punctuation_and_unpunctuated_text_is_one_chunk() {
        assert_eq!(
            split("ab, cd.", PunctuationPauses::DEFAULT),
            [("ab,".to_owned(), 150), ("cd.".to_owned(), 0)]
        );
        assert_eq!(
            split("ab cd ef gh", PunctuationPauses::DEFAULT),
            [("ab cd ef gh".to_owned(), 0)]
        );
    }

    #[test]
    fn punctuation_runs_and_leading_punctuation_do_not_make_empty_chunks() {
        assert_eq!(
            split("ab?! cd", PunctuationPauses::DEFAULT),
            [("ab?!".to_owned(), 300), ("cd".to_owned(), 0)]
        );
        assert_eq!(
            split(". ab", PunctuationPauses::DEFAULT),
            [(". ab".to_owned(), 0)]
        );
    }

    #[test]
    fn an_ellipsis_takes_its_own_longer_silence() {
        assert_eq!(
            split("ab… cd. ef", PunctuationPauses::DEFAULT),
            [
                ("ab…".to_owned(), 450),
                ("cd.".to_owned(), 300),
                ("ef".to_owned(), 0)
            ]
        );
    }

    #[test]
    fn an_ellipsis_run_with_a_question_takes_the_longest_pause_and_keeps_the_mark() {
        assert_eq!(
            split("ab…? cd", PunctuationPauses::DEFAULT),
            [("ab…?".to_owned(), 450), ("cd".to_owned(), 0)]
        );
        assert_eq!(
            split("ab?… cd", PunctuationPauses::DEFAULT),
            [("ab?…".to_owned(), 450), ("cd".to_owned(), 0)]
        );
    }

    #[test]
    fn disabled_pauses_keep_a_single_chunk() {
        assert_eq!(
            split("ab, cd… ef", PunctuationPauses::NONE),
            [("ab, cd… ef".to_owned(), 0)]
        );
    }
}
