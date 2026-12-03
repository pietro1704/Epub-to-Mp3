use super::*;

#[test]
fn portuguese_sentence_endings_survive_phonemization() {
    let sentences =
        text_to_phonemes("Olá, João. Você está bem? Que ótimo!", "pt-br", None).unwrap();
    assert_eq!(sentences.len(), 3);
    for (sentence, ending) in sentences.iter().zip(['.', '?', '!']) {
        assert!(
            sentence.ends_with(ending),
            "{sentence:?} must end in {ending}"
        );
    }
    assert!(sentences[0].contains(", "));
}

#[test]
fn portuguese_subclauses_keep_punctuation_and_word_separation() {
    let sentences = text_to_phonemes("Primeiro, ouça: leia; depois fale.", "pt-br", None).unwrap();
    assert_eq!(sentences.len(), 1);
    for boundary in [", ", ": ", "; "] {
        assert!(
            sentences[0].contains(boundary),
            "Missing {boundary:?}: {sentences:?}"
        );
    }
}

#[test]
fn accented_text_and_decimal_comma_remain_inside_the_sentence() {
    let sentences = text_to_phonemes("A maçã custa 3,14 reais. Está bom?", "pt-br", None).unwrap();
    assert_eq!(sentences.len(), 2);
    assert!(sentences[0].ends_with('.'));
    assert!(sentences[1].ends_with('?'));
    assert!(
        !sentences[0].contains(", "),
        "A decimal is not a clause break"
    );
    assert!(!sentences.join("").contains('\u{fffd}'));
}

#[test]
fn empty_input_and_unpunctuated_eof_do_not_invent_punctuation() {
    assert!(text_to_phonemes("", "pt-br", None).unwrap().is_empty());
    let sentences = text_to_phonemes("Olá", "pt-br", None).unwrap();
    assert_eq!(sentences.len(), 1);
    assert!(!sentences[0].ends_with(['.', '?', '!']));
}

#[test]
fn invalid_requests_leave_the_next_valid_voice_usable() {
    let expected = text_to_phonemes("Olá, João!", "pt-br", None).unwrap();
    for (text, voice) in [
        ("Olá", "missing-voice-for-regression"),
        ("Olá\0João", "pt-br"),
        ("Olá", "pt\0br"),
    ] {
        assert!(text_to_phonemes(text, voice, None).is_err());
        assert_eq!(
            text_to_phonemes("Olá, João!", "pt-br", None).unwrap(),
            expected
        );
    }
}

#[test]
fn concurrent_requests_preserve_each_voice_and_its_clause_buffer() {
    let input = "Olá, João! Você está bem?";
    let voices = ["pt-br", "en-US", "ar"];
    let expected: Vec<_> = voices
        .iter()
        .map(|voice| text_to_phonemes(input, voice, None).unwrap())
        .collect();
    assert_ne!(expected[0], expected[1]);
    std::thread::scope(|scope| {
        for (voice, expected) in voices.iter().zip(&expected) {
            scope.spawn(move || {
                for _ in 0..4 {
                    assert_eq!(&text_to_phonemes(input, voice, None).unwrap(), expected);
                }
            });
        }
    });
}

/// eSpeak splits long clauses and the loop splits lines on its own; neither is punctuation,
/// so no punctuation token (which Piper turns into a pause) may appear in their phonemes.
#[test]
fn long_unpunctuated_text_and_wrapped_lines_never_gain_punctuation() {
    let long = "the old keeper of the lighthouse walked slowly down the winding stairs of the tower \
                while the storm that had been gathering over the grey sea for most of the afternoon \
                finally broke across the rocks and the harbour wall and the small fishing boats \
                tied up beside the quay";
    let wrapped = long.replace(" the ", "\nthe ");
    for (voice, text) in [("en-US", long), ("en-US", wrapped.as_str())] {
        let phonemes = text_to_phonemes(text, voice, None).unwrap().join(" ");
        assert!(
            !phonemes.contains(['.', ',', '?', '!', ':', ';']),
            "{phonemes:?}"
        );
    }
    let pt = "o velho guardião do farol desceu devagar a escada em caracol da torre enquanto a \
              tempestade que se acumulava sobre o mar cinzento durante quase toda a tarde \
              finalmente desabou sobre as rochas e o muro do porto";
    let phonemes = text_to_phonemes(&pt.replace(" a ", "\na "), "pt-br", None)
        .unwrap()
        .join(" ");
    assert!(
        !phonemes.contains(['.', ',', '?', '!', ':', ';']),
        "{phonemes:?}"
    );
}

/// eSpeak ends a clause that fills its buffer (about 725 bytes) with no punctuation at all.
/// That is not a pause: the words on both sides must stay separate phoneme words.
#[test]
fn a_clause_cut_by_the_buffer_keeps_its_word_separator() {
    let text = "keeper walked slowly ".repeat(60);
    let sentences = text_to_phonemes(&text, "en-US", None).unwrap();
    let phonemes = sentences.join(" ");
    assert!(
        !phonemes.contains(['.', ',', '?', '!', ':', ';']),
        "{phonemes:?}"
    );
    assert_eq!(phonemes.split_whitespace().count(), 180, "{phonemes:?}");
}

/// eSpeak drops "..." and "…" without a trace in the IPA. Piper's phoneme alphabet has no
/// ellipsis either, so the phonemizer must leave a marker for the pause planner.
#[test]
fn three_dots_and_the_ellipsis_character_leave_a_pause_marker() {
    for (voice, text) in [
        ("pt-br", "Ele hesitou... depois falou baixinho."),
        ("pt-br", "Ele hesitou… depois falou baixinho."),
        ("pt-br", "Ele hesitou.... depois falou baixinho."),
        ("en-US", "He hesitated... then spoke softly."),
        ("en-US", "He hesitated… then spoke softly."),
    ] {
        let sentences = text_to_phonemes(text, voice, None).unwrap();
        assert_eq!(sentences.len(), 1, "{text:?}: {sentences:?}");
        let phonemes = &sentences[0];
        assert_eq!(phonemes.matches('…').count(), 1, "{text:?}: {phonemes:?}");
        assert!(phonemes.ends_with('.'), "{text:?}: {phonemes:?}");
        let (before, after) = phonemes.split_once('…').unwrap();
        assert!(
            !before.is_empty() && !before.ends_with(' ') && after.starts_with(' '),
            "{text:?}: {phonemes:?}"
        );
    }
}

#[test]
fn an_ellipsis_before_a_new_sentence_and_a_question_keeps_both_marks() {
    let sentences = text_to_phonemes("Espera... Quem está aí?", "pt-br", None).unwrap();
    let phonemes = sentences.join(" ");
    assert!(phonemes.contains('…'), "{phonemes:?}");
    assert!(phonemes.ends_with('?'), "{phonemes:?}");
}

/// An abbreviation's full stop is not a sentence end: eSpeak reports one anyway when a
/// capital follows, which would split the sentence and add a pause after "Sr.".
#[test]
fn an_abbreviation_before_a_name_does_not_end_the_sentence() {
    for (voice, text) in [
        ("pt-br", "Ele chamou o Sr. Silva depois do almoço."),
        ("pt-br", "A Dra. Lima saiu cedo."),
        ("pt-br", "O Prof. Alves chegou."),
        ("pt-br", "Foi J. Silva quem chegou."),
        ("pt-br", "Veja a Fig. 3 e o Art. 5 da lei."),
        ("en-US", "He called Mr. Smith after lunch."),
        ("en-US", "Dr. Jones left early."),
    ] {
        let sentences = text_to_phonemes(text, voice, None).unwrap();
        assert_eq!(sentences.len(), 1, "{text:?}: {sentences:?}");
        let phonemes = &sentences[0];
        assert!(phonemes.ends_with('.'), "{text:?}: {phonemes:?}");
        assert!(
            !phonemes[..phonemes.len() - 1].contains('.'),
            "{text:?}: {phonemes:?}"
        );
        assert!(!phonemes.contains("  "), "{text:?}: {phonemes:?}");
    }
}

#[test]
fn a_word_that_is_not_an_abbreviation_still_ends_its_sentence() {
    for (voice, text) in [
        ("pt-br", "Ele saiu. Silva ficou."),
        ("pt-br", "Ele viu o senhor. Silva ficou."),
        ("en-US", "He left the room. Smith stayed."),
    ] {
        let sentences = text_to_phonemes(text, voice, None).unwrap();
        assert_eq!(sentences.len(), 2, "{text:?}: {sentences:?}");
    }
}

/// Piper takes the question intonation from the "?" phoneme, so it must reach the model
/// at the end of its own sentence and clause, quoted or after a dialogue dash.
#[test]
fn question_marks_survive_quotes_dashes_and_following_speech_tags() {
    for text in [
        "Será que ele vem? Não sei.",
        "\"Vamos agora?\" disse ele.",
        "— Quem é você? — perguntou ela.",
    ] {
        let sentences = text_to_phonemes(text, "pt-br", None).unwrap();
        assert!(sentences.join(" ").contains('?'), "{text:?}: {sentences:?}");
    }
}
