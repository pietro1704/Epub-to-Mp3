//! Text for the browser's Piper phonemizer, with the native engine's rules.
//!
//! The browser phonemizes with eSpeak NG compiled to WebAssembly, so it cannot run the
//! native clause loop of `espeak-rs`. It gets the same behaviour by rewriting the text
//! first, with the native sources:
//!
//! - `speech_text`: ornament and divider glyphs are dropped, clock times become words.
//! - `abbreviation`: the full stop of "Dr." before a name must not end the sentence.
//!   The wasm phonemizer would report a sentence end after "doutor" and Piper would give the
//!   rest of the phrase a new, falling intonation.
use wasm_bindgen::prelude::*;

#[allow(dead_code)]
#[path = "../../../native/vendor/espeak-rs/src/speech_text.rs"]
mod speech_text;

// The abbreviation rule the sentence marks already load from the same file.
use crate::piper_marks::rules::abbreviation;

/// No-break space: eSpeak keeps the abbreviation entry ("Art." -> "artigo") but no longer
/// sees a full stop followed by a space, so it does not end the clause.
const NO_BREAK_SPACE: char = '\u{a0}';

/// Portuguese abbreviations whose reading depends on the full stop ("Art." is "artigo",
/// "Art" is the letters). Dropping the stop changes the word, so they keep it.
const PORTUGUESE_NEEDS_STOP: &[&str] = &["art", "arts", "núm", "pág", "págs", "sto", "sta"];

fn phonemizer_text(text: &str, voice: &str) -> String {
    let text = speech_text::for_speech(text);
    let portuguese = voice.to_ascii_lowercase().starts_with("pt");
    let mut out = String::with_capacity(text.len());
    let mut copied = 0;
    for (dot, _) in text.match_indices('.') {
        let (head, rest) = (&text[..=dot], &text[dot + 1..]);
        // Only a stop followed by a plain space is rewritten: "Dr.Pedro" is not a sentence end.
        if !rest.starts_with(' ') {
            continue;
        }
        let Some(word) = abbreviation::continuing_word(head, rest) else {
            continue;
        };
        out.push_str(&text[copied..dot]);
        let lower = word.to_lowercase();
        if portuguese && PORTUGUESE_NEEDS_STOP.contains(&lower.as_str()) {
            out.push('.');
            out.push(NO_BREAK_SPACE);
            copied = dot + 2;
        } else {
            copied = dot + 1;
        }
    }
    out.push_str(&text[copied..]);
    out
}

/// The text to hand to the browser phonemizer for the eSpeak `voice`.
/// The reader's text and the sentence marks keep the original characters.
#[wasm_bindgen]
pub fn piper_phonemizer_text_v1(text: &str, voice: &str) -> String {
    phonemizer_text(text, voice)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_title_after_a_comma_or_a_sentence_keeps_its_phrase_together() {
        assert_eq!(
            phonemizer_text("Ontem, Dr. Pedro chegou.", "pt-br"),
            "Ontem, Dr Pedro chegou."
        );
        assert_eq!(
            phonemizer_text("Dra. Ana saiu. Prof. Lima ficou.", "pt-br"),
            "Dra Ana saiu. Prof Lima ficou."
        );
        assert_eq!(
            phonemizer_text("He met Mr. Brown today.", "en-us"),
            "He met Mr Brown today."
        );
    }

    #[test]
    fn an_initial_loses_its_stop_in_both_languages() {
        for voice in ["pt-br", "en-us"] {
            assert_eq!(
                phonemizer_text("Foi J. Silva embora.", voice),
                "Foi J Silva embora."
            );
        }
    }

    #[test]
    fn abbreviations_read_differently_without_their_stop_keep_it_in_portuguese() {
        assert_eq!(
            phonemizer_text("Veja o Art. 5 e a Pág. 3.", "pt-br"),
            "Veja o Art.\u{a0}5 e a Pág.\u{a0}3."
        );
        assert_eq!(phonemizer_text("See Art. 5.", "en-us"), "See Art 5.");
    }

    #[test]
    fn real_sentence_ends_and_glued_stops_are_left_alone() {
        for text in [
            "Ele viu o senhor. Silva saiu.",
            "Ele comprou pão, etc. Depois saiu.",
            "Ele chamou o Sr. silva.",
            "Dr.Pedro chegou.",
            "Terminou. Fim.",
        ] {
            assert_eq!(phonemizer_text(text, "pt-br"), text);
        }
    }

    #[test]
    fn ornaments_dividers_and_clock_times_follow_the_native_text() {
        assert_eq!(
            phonemizer_text("Ele saiu.\n***\nElla voltou.", "pt-br"),
            "Ele saiu.\n\nElla voltou."
        );
        assert_eq!(
            phonemizer_text("Fim\n\u{2724}\u{2724}\u{2724}\nVolta.", "pt-br"),
            "Fim\n\nVolta."
        );
        assert_eq!(
            phonemizer_text("Saiu \u{e0}s 10h30.", "pt-br"),
            "Saiu \u{e0}s 10 horas e 30."
        );
    }
}
