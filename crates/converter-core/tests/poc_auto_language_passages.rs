//! POC-AUTO-LANGUAGE-PASSAGES: how well does the existing per-sentence language detection
//! (`language::passages`) switch language for foreign passages in any book/language pair?
//! Synthetic text only. Run with `-- --nocapture` to read the measurements.

use converter_core::language::passages;
use std::time::Instant;

struct Case {
    book: &'static str,
    text: &'static str,
    /// Substring that must be read in this language; `None` means the book language.
    expect: &'static [(&'static str, &'static str)],
}

const CASES: &[Case] = &[
    Case {
        book: "pt",
        text: "O autor retorna ao tema na segunda parte do livro. The committee decided that the proposal should be revised before the next meeting. Depois disso, a discussão seguiu para outro assunto.",
        expect: &[("The committee decided", "en"), ("Depois disso", "pt")],
    },
    Case {
        book: "pt",
        text: "Ele leu o texto original. Nota: see the appendix for a complete list of the sources used in this chapter. Em seguida, voltou ao início.",
        expect: &[("see the appendix", "en"), ("Em seguida", "pt")],
    },
    Case {
        book: "pt",
        text: "Um aviso curto. Good morning. Outro aviso curto.",
        expect: &[("Good morning", "pt")],
    },
    Case {
        book: "pt",
        text: "Eles viajaram para Nova York e depois para San Francisco, onde ficaram na casa de João Silva.",
        expect: &[("Nova York", "pt"), ("San Francisco", "pt")],
    },
    Case {
        book: "en",
        text: "The author returns to the theme in the second part of the book. La escuela está cerca de la plaza principal y todos los niños llegan temprano cada mañana. After that the discussion moved on.",
        expect: &[("La escuela", "es"), ("After that", "en")],
    },
    Case {
        book: "en",
        text: "He quoted the old saying. Der Mensch ist, was er isst, und das gilt auch heute noch für alle Menschen. Then he left.",
        expect: &[("Der Mensch", "de"), ("Then he left", "en")],
    },
    Case {
        book: "es",
        text: "El autor vuelve al tema en la segunda parte del libro. Le comité a décidé que la proposition devait être révisée avant la prochaine réunion. Después, la discusión siguió.",
        expect: &[("Le comité", "fr"), ("Después", "es")],
    },
    Case {
        book: "pt",
        text: "Ele disse que \"the quick brown fox jumps over the lazy dog every single morning\" era uma frase famosa.",
        expect: &[("the quick brown fox", "en")],
    },
];

fn language_of(
    text: &str,
    found: &[converter_core::language::LanguagePassage],
    needle: &str,
) -> Option<String> {
    let at = text.find(needle)?;
    found
        .iter()
        .find(|passage| passage.bytes.contains(&at))
        .and_then(|passage| passage.language.clone())
        .map(|tag| tag.split('-').next().unwrap_or(&tag).to_string())
}

#[test]
fn measure_detection_on_foreign_passages() {
    let (mut right, mut total) = (0, 0);
    for case in CASES {
        let found = passages(case.text, &[], Some(case.book), &[], 0, 0, None);
        for (needle, expected) in case.expect {
            total += 1;
            let got = language_of(case.text, &found, needle);
            let ok = got.as_deref() == Some(*expected);
            right += usize::from(ok);
            println!(
                "{} book={} {:<28} want={expected} got={got:?}",
                if ok { "OK  " } else { "MISS" },
                case.book,
                needle
            );
        }
    }
    println!("precision on the corpus: {right}/{total}");
}

#[test]
fn cost_per_chapter() {
    let sentence = "O comitê decidiu que a proposta deveria ser revisada antes da próxima reunião. The committee decided that the proposal should be revised. ";
    let chapter = sentence.repeat(400); // about 5,000 words
    let started = Instant::now();
    let found = passages(&chapter, &[], Some("pt"), &[], 0, 0, None);
    println!(
        "chapter of {} chars: {} passages in {:?}",
        chapter.len(),
        found.len(),
        started.elapsed()
    );
}

#[test]
fn known_gaps_are_the_ones_the_findings_note_lists() {
    // Gap 1: a quotation inside one sentence is not split out (sentence granularity).
    let text = "Ele disse que \"the quick brown fox jumps over the lazy dog every single morning\" era uma frase famosa.";
    let found = passages(text, &[], Some("pt"), &[], 0, 0, None);
    assert_eq!(
        language_of(text, &found, "the quick brown fox").as_deref(),
        Some("pt")
    );
    // Gap 2 (fixed): a short sentence after a foreign one keeps the book language.
    let text = "He quoted the old saying. Der Mensch ist, was er isst, und das gilt auch heute noch für alle Menschen. Then he left.";
    let found = passages(text, &[], Some("en"), &[], 0, 0, None);
    assert_eq!(
        language_of(text, &found, "Then he left").as_deref(),
        Some("en")
    );
    assert_eq!(
        language_of(text, &found, "Der Mensch").as_deref(),
        Some("de")
    );
}
