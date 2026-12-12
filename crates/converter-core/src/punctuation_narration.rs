//! Localized punctuation spoken by TTS while the reader keeps the original text.
use std::borrow::Cow;

use serde::{Deserialize, Serialize};

/// Additive preferences. Both punctuation groups are narrated unless disabled.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct PunctuationNarration {
    pub quotes: bool,
    pub parentheses: bool,
}

impl Default for PunctuationNarration {
    fn default() -> Self {
        Self {
            quotes: true,
            parentheses: true,
        }
    }
}

impl PunctuationNarration {
    pub fn is_default(&self) -> bool {
        *self == Self::default()
    }

    /// Old audio already has the all-disabled behavior. Version the policy only
    /// when at least one group is enabled.
    pub(crate) fn profile(&self) -> Option<&'static str> {
        match (self.quotes, self.parentheses) {
            (true, true) => Some("spoken-quotes-and-parentheses-v1"),
            (true, false) => Some("spoken-quotes-v1"),
            (false, true) => Some("spoken-parentheses-v1"),
            (false, false) => None,
        }
    }
}

struct Words {
    quotes: [&'static str; 2],
    parentheses: [&'static str; 2],
}

fn words(language: Option<&str>) -> Words {
    let tag = language.unwrap_or_default();
    let primary = tag.split(['-', '_']).next().unwrap_or_default();
    let (quotes, parentheses) = match primary.to_ascii_lowercase().as_str() {
        "pt" => (
            ["abre aspas", "fecha aspas"],
            ["abre parênteses", "fecha parênteses"],
        ),
        "es" => (
            ["abre comillas", "cierra comillas"],
            ["abre paréntesis", "cierra paréntesis"],
        ),
        "de" => (
            ["Anführungszeichen auf", "Anführungszeichen zu"],
            ["Klammer auf", "Klammer zu"],
        ),
        "fr" => (
            ["ouvrez les guillemets", "fermez les guillemets"],
            ["ouvrez la parenthèse", "fermez la parenthèse"],
        ),
        "it" => (
            ["apri virgolette", "chiudi virgolette"],
            ["apri parentesi", "chiudi parentesi"],
        ),
        _ => (["quote", "end quote"], ["open paren", "close paren"]),
    };
    Words {
        quotes,
        parentheses,
    }
}

#[derive(Clone, Copy)]
struct Marker {
    offset: usize,
    words: &'static str,
    opening: bool,
}

#[derive(Default)]
pub struct PunctuationPlan {
    markers: Vec<Marker>,
}

pub struct SpokenPunctuation<'a> {
    pub text: Cow<'a, str>,
    offsets: Option<Vec<Option<usize>>>,
}

impl SpokenPunctuation<'_> {
    /// Returns the relative source offset for a spoken scalar, if it came
    /// from the source rather than inserted closing words or whitespace.
    pub fn source_offset(&self, spoken_offset: usize) -> Option<usize> {
        match &self.offsets {
            Some(offsets) => offsets.get(spoken_offset).copied().flatten(),
            None => Some(spoken_offset),
        }
    }

    pub fn into_parts(self) -> (Option<String>, Option<Vec<Option<usize>>>) {
        let text = match self.text {
            Cow::Borrowed(_) => None,
            Cow::Owned(text) => Some(text),
        };
        (text, self.offsets)
    }
}

impl PunctuationPlan {
    pub fn new(text: &str, language: Option<&str>, policy: PunctuationNarration) -> Self {
        if policy.profile().is_none() {
            return Self::default();
        }
        let words = words(language);
        let mut plan = Self::default();
        let mut quotes = Vec::<(usize, char)>::new();
        let mut chars = text.chars().enumerate().peekable();
        let mut previous = None;
        while let Some((offset, c)) = chars.next() {
            if policy.parentheses {
                match c {
                    '(' => plan.push(offset, words.parentheses, true),
                    ')' => plan.push(offset, words.parentheses, false),
                    _ => {}
                }
            }
            if policy.quotes {
                let next = chars.peek().map(|(_, c)| *c);
                let word_before = previous.is_some_and(char::is_alphanumeric);
                let word_after = next.is_some_and(char::is_alphanumeric);
                let ambiguous = matches!(c, '\'' | '’' | '"');
                let close = quotes
                    .last()
                    .is_some_and(|&(_, expected)| expected == c && (!ambiguous || !word_after));
                if close {
                    let (start, _) = quotes.pop().expect("matching quote");
                    plan.push(start, words.quotes, true);
                    plan.push(offset, words.quotes, false);
                } else if let Some(expected) = match c {
                    '“' => Some('”'),
                    '„' => Some('“'),
                    '«' => Some('»'),
                    '‘' => Some('’'),
                    '"' if !word_before
                        && next.is_some_and(|next| !next.is_whitespace() && next != '"') =>
                    {
                        Some(c)
                    }
                    '\'' if !word_before && word_after => Some(c),
                    _ => None,
                } {
                    quotes.push((offset, expected));
                }
            }
            previous = Some(c);
        }
        plan.markers.sort_unstable_by_key(|marker| marker.offset);
        plan
    }

    fn push(&mut self, offset: usize, words: [&'static str; 2], opening: bool) {
        self.markers.push(Marker {
            offset,
            words: words[usize::from(!opening)],
            opening,
        });
    }

    /// Renders a source slice of the text used to build this plan.
    pub fn render<'a>(&self, source: &'a str, offset: usize) -> SpokenPunctuation<'a> {
        let start = self
            .markers
            .partition_point(|marker| marker.offset < offset);
        let mut markers = self.markers[start..].iter().peekable();
        if markers
            .peek()
            .is_none_or(|m| m.offset >= offset + source.chars().count())
        {
            return SpokenPunctuation {
                text: Cow::Borrowed(source),
                offsets: None,
            };
        }
        let mut text = String::with_capacity(source.len());
        let mut offsets = Vec::new();
        let mut chars = source.chars().enumerate().peekable();
        while let Some((index, c)) = chars.next() {
            if let Some(marker) = markers.next_if(|marker| marker.offset == offset + index) {
                if text.ends_with(|c: char| !c.is_whitespace() && !matches!(c, '(' | '[' | '{')) {
                    text.push(' ');
                    offsets.push(None);
                }
                text.push_str(marker.words);
                offsets.extend(
                    marker
                        .words
                        .chars()
                        .enumerate()
                        .map(|(i, _)| (marker.opening && i == 0).then_some(index)),
                );
                if chars.peek().is_some_and(|(_, next)| {
                    next.is_alphanumeric()
                        || (marker.opening
                            && !next.is_whitespace()
                            && !matches!(next, ')' | ']' | '}' | '.' | ',' | ':' | ';' | '!' | '?'))
                }) {
                    text.push(' ');
                    offsets.push(None);
                }
            } else {
                text.push(c);
                offsets.push(Some(index));
            }
        }
        SpokenPunctuation {
            text: Cow::Owned(text),
            offsets: Some(offsets),
        }
    }
}

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Request {
    text: String,
    language: Option<String>,
    #[serde(default)]
    punctuation_narration: PunctuationNarration,
}

/// JSON string with the spoken layer for a complete input passage.
pub fn narration_text_json(request_json: &str) -> Result<String, serde_json::Error> {
    let request: Request = serde_json::from_str(request_json)?;
    let plan = PunctuationPlan::new(
        &request.text,
        request.language.as_deref(),
        request.punctuation_narration,
    );
    serde_json::to_string(&plan.render(&request.text, 0).text)
}
