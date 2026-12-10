//! Sentence boundaries on the EPUB narration axis.
use super::is_break;

pub(super) fn sentence_end(scalars: &[(char, usize)], start: usize, index: usize) -> Option<usize> {
    let (punctuation, _) = scalars[index];
    if !matches!(punctuation, '.' | '?' | '!' | '…') {
        return None;
    }
    let mut end = index;
    while scalars
        .get(end + 1)
        .is_some_and(|(next, _)| matches!(next, '"' | '\'' | '”' | '’' | '»' | ')' | ']'))
    {
        end += 1;
    }
    if scalars
        .get(end + 1)
        .is_some_and(|(next, _)| !is_break(*next))
    {
        return None;
    }
    if punctuation == '.' && end == index && end + 1 < scalars.len() {
        let word_start = scalars[start..index]
            .iter()
            .rposition(|(c, _)| !c.is_alphabetic())
            .map_or(start, |offset| start + offset + 1);
        let word: String = scalars[word_start..index].iter().map(|(c, _)| c).collect();
        if crate::tts_session::is_abbreviation(&word) {
            return None;
        }
    }
    Some(end)
}

#[cfg(test)]
mod tests {
    use crate::sentence_spans::sentence_timing_json;
    use serde_json::{json, Value};

    #[test]
    fn block_boundaries_and_sentences_share_the_audio_scalar_axis() {
        let html = "<html><head><title>metadata</title></head><body>\
            <h2>Chegada 👋🏽</h2><p>Ana de Souza</p><h3>Introdução</h3>\
            <p>O Prof. Silva disse: “Foram 3.5 km.” O Sr. \n Nunes voltou.</p>\
            <p>Encerrou com Dr.</p><p>Próximo bloco.</p></body></html>";
        let expected = [
            "Chegada 👋🏽",
            "Ana de Souza",
            "Introdução",
            "O Prof. Silva disse: “Foram 3.5 km.”",
            "O Sr. Nunes voltou.",
            "Encerrou com Dr.",
            "Próximo bloco.",
        ];
        let response: Value = serde_json::from_str(
            &sentence_timing_json(
                &json!({
                    "chapterIndex": 1, "text": "legacy reader text", "narrationHtml": html,
                })
                .to_string(),
            )
            .unwrap(),
        )
        .unwrap();
        let source = expected.join(" ");
        assert_eq!(response["sourceText"], source);
        let spans = response["spans"].as_array().unwrap();
        assert_eq!(spans.len(), expected.len());
        let mut offset = 0;
        for (index, (span, text)) in spans.iter().zip(expected).enumerate() {
            let end = offset + text.chars().count();
            assert_eq!(
                *span,
                json!({
                    "id": format!("1:{index}"), "text": text, "startChar": offset, "endChar": end,
                })
            );
            offset = end + 1;
        }
    }

    #[test]
    fn empty_markup_keeps_the_legacy_text_axis() {
        let legacy = json!({"chapterIndex": 1, "text": "A. B.", "durationSeconds": 2});
        let mut with_markup = legacy.clone();
        with_markup["narrationHtml"] = json!("<head><title>No narrated text</title></head><body/>");
        assert_eq!(
            sentence_timing_json(&legacy.to_string()).unwrap(),
            sentence_timing_json(&with_markup.to_string()).unwrap(),
        );
    }
}
