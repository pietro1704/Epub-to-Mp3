// eSpeak translate.h clause values; same mapping as rhasspy/piper-phonemize.
const SENTENCE: i32 = 0x0008_0000;
const CLAUSE: i32 = 0x0004_0000;
/// eSpeak's terminator for "..." and "…": a clause with a trailing-off intonation that the
/// IPA output does not mark at all.
const ELLIPSIS: i32 = 30 | 0x9000 | CLAUSE;
/// The ellipsis marker in the phoneme text. Piper's alphabet has no id for it: the pause
/// planner reads it and the model never sees it.
pub(super) const ELLIPSIS_MARK: &str = "… ";
/// The full stop terminator of a sentence.
pub(super) const PERIOD: i32 = 40 | SENTENCE;

pub(super) fn append_terminator(output: &mut String, terminator: i32) -> bool {
    let punctuation = match terminator & 0x000f_ffff {
        PERIOD => ".",
        ELLIPSIS => ELLIPSIS_MARK,
        value if value == (40 | 0x2000 | SENTENCE) => "?",
        value if value == (45 | 0x3000 | SENTENCE) => "!",
        value if value == (20 | 0x1000 | CLAUSE) => ", ",
        value if value == (30 | CLAUSE) => ": ",
        value if value == (30 | 0x1000 | CLAUSE) => "; ",
        _ => "",
    };
    output.push_str(punctuation);
    terminator & SENTENCE != 0
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn non_clause_metadata_does_not_hide_punctuation() {
        let mut output = "ipa".to_owned();
        assert!(append_terminator(&mut output, 40 | SENTENCE | 0x0040_0000));
        assert_eq!(output, "ipa.");
    }

    #[test]
    fn an_ellipsis_leaves_its_marker_without_closing_the_sentence() {
        let mut output = "ipa".to_owned();
        assert!(!append_terminator(&mut output, 0x0020_0000 | ELLIPSIS));
        assert_eq!(output, "ipa… ");
    }

    #[test]
    fn eof_and_paragraph_close_sentences_without_fabricating_punctuation() {
        for terminator in [40 | SENTENCE | 0x0001_0000, 70 | SENTENCE] {
            let mut output = "ipa".to_owned();
            assert!(append_terminator(&mut output, terminator));
            assert_eq!(output, "ipa");
        }
    }

    #[test]
    fn voice_change_is_neither_punctuation_nor_sentence_end() {
        let mut output = "ipa".to_owned();
        assert!(!append_terminator(&mut output, 0x0002_0000));
        assert_eq!(output, "ipa");
    }
}
