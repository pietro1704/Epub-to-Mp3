//! Localized punctuation spoken by TTS while the reader keeps the original text.
use std::borrow::Cow;

use serde::{Deserialize, Serialize};

fn is_false(value: &bool) -> bool {
    !*value
}

/// Additive preferences. Quotes and parentheses are narrated unless disabled; dashes and colons
/// are narrated only when enabled, so audio made before they existed keeps its cache identity.
#[derive(Debug, Clone, Copy, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default)]
pub struct PunctuationNarration {
    pub quotes: bool,
    pub parentheses: bool,
    #[serde(skip_serializing_if = "is_false")]
    pub dashes: bool,
    #[serde(skip_serializing_if = "is_false")]
    pub colons: bool,
}

impl Default for PunctuationNarration {
    fn default() -> Self {
        Self {
            quotes: true,
            parentheses: true,
            dashes: false,
            colons: false,
        }
    }
}

/// One book's own choices: a field left out keeps the general setting.
#[derive(Debug, Clone, Copy, Default, PartialEq, Eq, Serialize, Deserialize)]
#[serde(default, rename_all = "camelCase")]
pub struct PunctuationNarrationOverride {
    pub quotes: Option<bool>,
    pub parentheses: Option<bool>,
    pub dashes: Option<bool>,
    pub colons: Option<bool>,
}

impl PunctuationNarration {
    /// The general setting with this book's own choices on top.
    pub fn for_book(self, book: PunctuationNarrationOverride) -> Self {
        Self {
            quotes: book.quotes.unwrap_or(self.quotes),
            parentheses: book.parentheses.unwrap_or(self.parentheses),
            dashes: book.dashes.unwrap_or(self.dashes),
            colons: book.colons.unwrap_or(self.colons),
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
        match (self.quotes, self.parentheses, self.dashes, self.colons) {
            (true, true, false, false) => Some("spoken-quotes-and-parentheses-v2"),
            (true, false, false, false) => Some("spoken-quotes-v2"),
            (false, true, false, false) => Some("spoken-parentheses-v1"),
            (false, false, false, false) => None,
            (quotes, parentheses, dashes, colons) => {
                Some(match (quotes, parentheses, dashes, colons) {
                    (true, true, true, true) => "spoken-quotes-parentheses-dashes-colons-v2",
                    (true, true, true, false) => "spoken-quotes-parentheses-dashes-v2",
                    (true, true, false, true) => "spoken-quotes-parentheses-colons-v2",
                    (true, false, true, true) => "spoken-quotes-dashes-colons-v2",
                    (true, false, true, false) => "spoken-quotes-dashes-v2",
                    (true, false, false, true) => "spoken-quotes-colons-v2",
                    (false, true, true, true) => "spoken-parentheses-dashes-colons-v1",
                    (false, true, true, false) => "spoken-parentheses-dashes-v1",
                    (false, true, false, true) => "spoken-parentheses-colons-v1",
                    (false, false, true, true) => "spoken-dashes-colons-v1",
                    (false, false, true, false) => "spoken-dashes-v1",
                    _ => "spoken-colons-v1",
                })
            }
        }
    }
}

struct Words {
    quotes: [&'static str; 2],
    parentheses: [&'static str; 2],
    dash: &'static str,
    colon: &'static str,
}

fn words(language: Option<&str>) -> Words {
    let tag = language.unwrap_or_default();
    let primary = tag.split(['-', '_']).next().unwrap_or_default();
    let (quotes, parentheses, dash, colon) = match primary.to_ascii_lowercase().as_str() {
        "pt" => (
            ["abre aspas", "fecha aspas"],
            ["abre parênteses", "fecha parênteses"],
            "travessão",
            "dois-pontos",
        ),
        "es" => (
            ["abre comillas", "cierra comillas"],
            ["abre paréntesis", "cierra paréntesis"],
            "raya",
            "dos puntos",
        ),
        "de" => (
            ["Anführungszeichen auf", "Anführungszeichen zu"],
            ["Klammer auf", "Klammer zu"],
            "Gedankenstrich",
            "Doppelpunkt",
        ),
        "fr" => (
            ["ouvrez les guillemets", "fermez les guillemets"],
            ["ouvrez la parenthèse", "fermez la parenthèse"],
            "tiret",
            "deux-points",
        ),
        "it" => (
            ["apri virgolette", "chiudi virgolette"],
            ["apri parentesi", "chiudi parentesi"],
            "trattino",
            "due punti",
        ),
        _ => (
            ["quote", "end quote"],
            ["open paren", "close paren"],
            "dash",
            "colon",
        ),
    };
    Words {
        quotes,
        parentheses,
        dash,
        colon,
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
        // (offset, expected closer, opened by an inverted `»`).
        let mut quotes = Vec::<(usize, char, bool)>::new();
        let mut chars = text.chars().enumerate().peekable();
        let mut previous: Option<char> = None;
        while let Some((offset, c)) = chars.next() {
            if policy.dashes {
                // An em dash is always a pause or a dialogue mark; an en dash only between spaces,
                // so a range such as "10–12" stays as written.
                let spaced = previous.is_some_and(char::is_whitespace)
                    && chars.peek().is_some_and(|(_, next)| next.is_whitespace());
                if c == '—' || (c == '–' && spaced) {
                    plan.push(offset, [words.dash, words.dash], true);
                }
            }
            if policy.colons && c == ':' {
                // "12:30" and "http://" keep their colon: only one that ends a clause is spoken.
                if chars.peek().is_none_or(|(_, next)| next.is_whitespace()) {
                    plan.push(offset, [words.colon, words.colon], true);
                }
            }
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
                // `”`, `«` and a `»` that closes cannot be elision marks, so a stray opener left above
                // their own opener is dropped instead of hiding the whole quotation.
                let closes_by_search = matches!(c, '”' | '«' | '»') && !(c == '»' && word_after);
                let matches_top = |&(_, expected, inverted): &(usize, char, bool)| {
                    expected == c && (!ambiguous || !word_after)
                        || (inverted && c == '»' && !word_after && word_before)
                };
                let close_at = if quotes.last().is_some_and(matches_top) {
                    Some(quotes.len() - 1)
                } else if closes_by_search {
                    quotes.iter().rposition(matches_top)
                } else {
                    None
                };
                if let Some(index) = close_at {
                    quotes.truncate(index + 1);
                    let (start, _, _) = quotes.pop().expect("matching quote");
                    plan.push(start, words.quotes, true);
                    plan.push(offset, words.quotes, false);
                } else if let Some((expected, inverted)) = match c {
                    '“' => Some(('”', false)),
                    '„' => Some(('“', false)),
                    '«' => Some(('»', false)),
                    // German and Danish `»Hallo«`; Swedish `»tack»` closes with `»` itself.
                    '»' if !word_before && word_after => Some(('«', true)),
                    '‘' => Some(('’', false)),
                    '"' if !word_before
                        && next.is_some_and(|next| !next.is_whitespace() && next != '"') =>
                    {
                        Some((c, false))
                    }
                    '\'' if !word_before && word_after => Some((c, false)),
                    _ => None,
                } {
                    quotes.push((offset, expected, inverted));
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
    /// This book's own choices over `punctuationNarration`.
    #[serde(default)]
    book_punctuation_narration: PunctuationNarrationOverride,
}

/// JSON string with the spoken layer for a complete input passage.
pub fn narration_text_json(request_json: &str) -> Result<String, serde_json::Error> {
    let request: Request = serde_json::from_str(request_json)?;
    let plan = PunctuationPlan::new(
        &request.text,
        request.language.as_deref(),
        request
            .punctuation_narration
            .for_book(request.book_punctuation_narration),
    );
    serde_json::to_string(&plan.render(&request.text, 0).text)
}
