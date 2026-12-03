//! Full stops that eSpeak reports as sentence ends but that belong to an abbreviation.
//!
//! eSpeak expands "Sr." to the word but still ends the sentence there when a capital letter
//! follows. Piper would then synthesize "o senhor." as a finished sentence, with falling
//! intonation, and the pause planner would add a sentence pause in the middle of the phrase.
//! Only abbreviations that precede a name, a number or a title are listed: words such as
//! "etc." can really end a sentence and keep their full stop.

/// Lowercase, no full stop. Portuguese first, then English.
const ABBREVIATIONS: &[&str] = &[
    "sr", "sra", "srta", "srs", "sras", "dr", "dra", "drs", "prof", "profa", "profs", "eng", "arq",
    "av", "gen", "cel", "maj", "sgt", "ten", "cap", "art", "arts", "fig", "figs", "vol", "vols",
    "núm", "pág", "págs", "sto", "sta", "exmo", "exma", "ilmo", "ilma", "mr", "mrs", "ms", "jr",
    "st", "mt", "col", "lt", "capt", "rev", "hon",
];

/// Whether the clause `source` (text read by eSpeak up to and including its full stop) ends in
/// an abbreviation or an initial, and `rest` (the text after it) goes on with a name, a title or
/// a number rather than a lowercase word. eSpeak reads one character past the full stop, so
/// `source` may end with the first letter of the next word.
pub fn continues_after_full_stop(source: &str, rest: &str) -> bool {
    continuing_word(source, rest).is_some()
}

/// The abbreviation or initial, as written, whose full stop `continues_after_full_stop`
/// accepts. For clients that rewrite the text before phonemizing instead of steering eSpeak's
/// clause loop.
pub fn continuing_word(source: &str, rest: &str) -> Option<String> {
    let dot = source.rfind('.')?;
    let (head, after) = (&source[..dot], &source[dot + 1..]);
    if after.chars().filter(|c| !c.is_whitespace()).count() > 1 {
        return None;
    }
    let next = after
        .chars()
        .chain(rest.chars())
        .find(|c| !c.is_whitespace())?;
    if !(next.is_uppercase() || next.is_ascii_digit()) {
        return None;
    }
    let word: String = head
        .chars()
        .rev()
        .take_while(|c| c.is_alphabetic())
        .collect::<Vec<_>>()
        .into_iter()
        .rev()
        .collect();
    let mut letters = word.chars();
    let accepted = match (letters.next(), letters.next()) {
        (None, _) => false,
        (Some(initial), None) => initial.is_uppercase(),
        _ => ABBREVIATIONS.contains(&word.to_lowercase().as_str()),
    };
    accepted.then_some(word)
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn titles_and_initials_before_a_capital_or_digit_continue() {
        for (source, rest) in [
            ("Ele chamou o Sr.", " Silva depois"),
            ("Ele chamou o Sr. S", "ilva depois"),
            ("A Dra.", "Lima"),
            ("Foi J.", " Silva"),
            ("Veja a Fig.", " 3"),
            ("He called Mr.", " Smith"),
        ] {
            assert!(continues_after_full_stop(source, rest), "{source}{rest}");
        }
    }

    #[test]
    fn ordinary_words_lowercase_continuations_and_the_end_of_the_text_do_not() {
        for (source, rest) in [
            ("Ele viu o senhor.", " Silva"),
            ("Ele chamou o Sr.", " silva"),
            ("Ele chamou o Sr.", ""),
            ("Ele comprou pão, etc.", " Depois saiu"),
            ("No plano a.", " Depois"),
            ("Terminou.", " Fim"),
        ] {
            assert!(!continues_after_full_stop(source, rest), "{source}{rest}");
        }
    }
}
