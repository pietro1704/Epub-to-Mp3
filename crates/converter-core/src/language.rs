//! Content-validated book language evidence and source-preserving passage routing.
use serde::{Deserialize, Serialize};
use std::collections::BTreeSet;
use std::ops::Range;
use unicode_segmentation::UnicodeSegmentation;

const SAMPLE_CHARS: usize = 1200;
const MAX_SAMPLES: usize = 32;
/// Inconclusive samples tolerated next to a single, unanimous conclusive language.
const MAX_TOLERATED_INCONCLUSIVE_SAMPLES: usize = 1;

#[derive(Debug, Clone, Default, Serialize, Deserialize, PartialEq, Eq)]
pub struct BookLanguageAnalysis {
    pub declared: Option<String>,
    pub confirmed: Option<String>,
    pub languages: Vec<String>,
    pub samples_examined: usize,
    pub inconclusive_samples: usize,
    pub detector: String,
}

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
pub struct LanguageOverride {
    pub chapter_index: usize,
    pub start: usize,
    pub end: usize,
    pub language: String,
}

impl LanguageOverride {
    pub fn validate(&self) -> Result<(), String> {
        if self.start >= self.end || !valid_tag(&self.language) {
            return Err("Invalid passage language correction".into());
        }
        Ok(())
    }
}

/// A range of a chapter's text (Unicode scalars) that the book's own markup tags with a language
/// (`lang` / `xml:lang`). It outranks detection and ranks below a manual or corrected language.
#[derive(Debug, Clone, PartialEq, Eq, Serialize, Deserialize)]
pub struct LanguageSpan {
    pub start: usize,
    pub end: usize,
    pub language: String,
}

#[derive(Debug, Clone, PartialEq, Eq)]
pub struct LanguagePassage {
    pub bytes: Range<usize>,
    pub scalars: Range<usize>,
    pub language: Option<String>,
}

pub fn valid_tag(tag: &str) -> bool {
    let parts = tag.split(['-', '_']).collect::<Vec<_>>();
    (2..=3).contains(&parts[0].len())
        && parts[0].bytes().all(|b| b.is_ascii_alphabetic())
        && parts.iter().skip(1).all(|part| {
            !part.is_empty() && part.len() <= 8 && part.bytes().all(|b| b.is_ascii_alphanumeric())
        })
}

/// Replaces an ISO 639-2 primary subtag with its BCP 47 two-letter form.
pub fn normalize_tag(tag: &str) -> String {
    let tag = tag.trim().replace('_', "-");
    let (primary, rest) = match tag.find('-') {
        Some(at) => tag.split_at(at),
        None => (tag.as_str(), ""),
    };
    let short = match primary.to_ascii_lowercase().as_str() {
        "eng" => "en",
        "por" => "pt",
        "spa" => "es",
        "fra" | "fre" => "fr",
        "deu" | "ger" => "de",
        "ita" => "it",
        "rus" => "ru",
        "zho" | "chi" => "zh",
        "jpn" => "ja",
        "kor" => "ko",
        "lat" => "la",
        "nld" | "dut" => "nl",
        "ell" | "gre" => "el",
        "ara" => "ar",
        _ => return tag,
    };
    format!("{short}{rest}")
}

fn base(tag: &str) -> &str {
    tag.split(['-', '_']).next().unwrap_or(tag)
}

fn tag(language: whatlang::Lang, declared: Option<&str>) -> String {
    let detected = match language.code() {
        "por" => "pt-BR",
        "eng" => "en-US",
        "spa" => "es-ES",
        "ita" => "it-IT",
        "fra" => "fr-FR",
        "deu" => "de-DE",
        "rus" => "ru",
        "cmn" => "zh",
        "jpn" => "ja",
        "kor" => "ko",
        "ara" => "ar",
        "hin" => "hi",
        "ben" => "bn",
        "ukr" => "uk",
        "kat" => "ka",
        "heb" => "he",
        "yid" => "yi",
        "pol" => "pl",
        "amh" => "am",
        "jav" => "jv",
        "nob" => "nb",
        "dan" => "da",
        "swe" => "sv",
        "fin" => "fi",
        "tur" => "tr",
        "nld" => "nl",
        "hun" => "hu",
        "ces" => "cs",
        "ell" => "el",
        "bul" => "bg",
        "bel" => "be",
        "mar" => "mr",
        "kan" => "kn",
        "ron" => "ro",
        "slv" => "sl",
        "hrv" => "hr",
        "srp" => "sr",
        "mkd" => "mk",
        "lit" => "lt",
        "lav" => "lv",
        "est" => "et",
        "tam" => "ta",
        "vie" => "vi",
        "urd" => "ur",
        "tha" => "th",
        "guj" => "gu",
        "uzb" => "uz",
        "pan" => "pa",
        "aze" => "az",
        "ind" => "id",
        "tel" => "te",
        "pes" => "fa",
        "mal" => "ml",
        "ori" => "or",
        "mya" => "my",
        "nep" => "ne",
        "sin" => "si",
        "khm" => "km",
        "tuk" => "tk",
        "aka" => "ak",
        "zul" => "zu",
        "sna" => "sn",
        "afr" => "af",
        "lat" => "la",
        "slk" => "sk",
        "cat" => "ca",
        "tgl" => "tl",
        "hye" => "hy",
        "cym" => "cy",
        "epo" => "eo",
        other => other,
    };
    declared
        .filter(|value| valid_tag(value) && base(value).eq_ignore_ascii_case(base(detected)))
        .unwrap_or(detected)
        .replace('_', "-")
}

fn informative(text: &str) -> bool {
    let minimum = match whatlang::detect_script(text) {
        Some(whatlang::Script::Latin) | None => 24,
        _ => 4,
    };
    text.chars()
        .filter(|value| value.is_alphabetic())
        .take(minimum)
        .count()
        >= minimum
}

pub fn detect(text: &str, declared: Option<&str>) -> Option<String> {
    // Distinct scripts carry useful evidence in shorter passages than Latin names.
    if !informative(text) {
        return None;
    }
    let info = whatlang::detect(text)?;
    info.is_reliable().then(|| tag(info.lang(), declared))
}

pub fn markup_language(html: &str) -> Option<String> {
    let mut reader = quick_xml::Reader::from_str(html);
    for _ in 0..128 {
        match reader.read_event() {
            Ok(
                quick_xml::events::Event::Start(element) | quick_xml::events::Event::Empty(element),
            ) => {
                if matches!(element.local_name().as_ref(), b"html" | b"body") {
                    for attribute in element.attributes().flatten() {
                        if matches!(attribute.key.as_ref(), b"lang" | b"xml:lang") {
                            if let Ok(value) = attribute.decoded_and_normalized_value(
                                quick_xml::XmlVersion::Implicit1_0,
                                reader.decoder(),
                            ) {
                                if valid_tag(&value) {
                                    return Some(value.replace('_', "-"));
                                }
                            }
                        }
                    }
                    if element.local_name().as_ref() == b"body" {
                        return None;
                    }
                }
            }
            Err(_) | Ok(quick_xml::events::Event::Eof) => return None,
            _ => {}
        }
    }
    None
}

/// Pure language analysis of a book file for clients that need the language
/// before a job exists (it applies the same sampling and confirmation rule as a
/// conversion). Reads and parses the file only; nothing is written.
#[cfg(not(target_arch = "wasm32"))]
pub fn analyze_book_file(
    path: &std::path::Path,
    cancelled: &dyn Fn() -> bool,
) -> Result<BookLanguageAnalysis, String> {
    let book = read_supported_book(path, cancelled)?;
    analyze_book(
        book.chapters.iter().map(|chapter| chapter.text.as_str()),
        book.language.as_deref(),
        cancelled,
    )
    .map_err(|_| "cancelled".to_owned())
}

#[cfg(not(target_arch = "wasm32"))]
fn read_supported_book(
    path: &std::path::Path,
    cancelled: &dyn Fn() -> bool,
) -> Result<crate::epub::Book, String> {
    if !path.is_file() {
        return Err(format!("book not found: {}", path.display()));
    }
    let extension = path
        .extension()
        .and_then(|value| value.to_str())
        .unwrap_or("")
        .to_ascii_lowercase();
    if extension != "epub" && extension != "pdf" {
        return Err(format!("unsupported book type: {extension}"));
    }
    let source = crate::book_input::read_book_source(path).map_err(|error| error.to_string())?;
    crate::book_input::parse_book_source_with_cancel(path, &source, cancelled)
        .map_err(|error| error.to_string())
}

/// The evidence sample and the whole-book profile of one book file (additive FFI payload).
#[cfg(not(target_arch = "wasm32"))]
pub fn analyze_book_file_with_profile(
    path: &std::path::Path,
    cancelled: &dyn Fn() -> bool,
) -> Result<(BookLanguageAnalysis, profile::BookLanguageProfile), String> {
    let book = read_supported_book(path, cancelled)?;
    let texts = || book.chapters.iter().map(|chapter| chapter.text.as_str());
    let analysis = analyze_book(texts(), book.language.as_deref(), cancelled)
        .map_err(|_| "cancelled".to_owned())?;
    let profile = profile::profile(texts(), book.language.as_deref(), cancelled)
        .map_err(|_| "cancelled".to_owned())?;
    Ok((analysis, profile))
}

/// Names the sampling and detector behind a [`BookLanguageAnalysis`]; stored analyses made
/// by another one are recomputed.
pub(crate) const BOOK_ANALYSIS_DETECTOR: &str = "whatlang-0.18/book-consensus-v1";

#[cfg(test)]
thread_local! {
    static BOOK_ANALYSES: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

/// Book analyses run on the calling thread, for tests that bound them per source.
#[cfg(test)]
pub(crate) fn book_analyses_on_this_thread() -> usize {
    BOOK_ANALYSES.with(std::cell::Cell::get)
}

/// Expand evenly distributed samples instead of repeatedly testing the opening.
/// Unknown content is never turned into a definite language by its metadata alone.
pub fn analyze_book<'a>(
    texts: impl IntoIterator<Item = &'a str>,
    declared: Option<&str>,
    cancelled: &dyn Fn() -> bool,
) -> Result<BookLanguageAnalysis, ()> {
    #[cfg(test)]
    BOOK_ANALYSES.with(|analyses| analyses.set(analyses.get() + 1));
    let mut candidates = Vec::new();
    for text in texts {
        if cancelled() {
            return Err(());
        }
        // Short bilingual chapters need independent evidence too. A single
        // majority prediction over both languages cannot establish consensus.
        for (sentence_start, sentence) in text.split_sentence_bound_indices() {
            if cancelled() {
                return Err(());
            }
            let mut boundaries = Vec::new();
            for (byte, _) in sentence.char_indices().step_by(SAMPLE_CHARS) {
                if cancelled() {
                    return Err(());
                }
                boundaries.push(byte);
            }
            boundaries.push(sentence.len());
            for pair in boundaries.windows(2) {
                let sample = &sentence[pair[0]..pair[1]];
                if informative(sample) {
                    let mut begin = (sentence_start + pair[0]).saturating_sub(400);
                    let mut end = (sentence_start + pair[1] + 400).min(text.len());
                    while !text.is_char_boundary(begin) {
                        begin += 1;
                    }
                    while !text.is_char_boundary(end) {
                        end -= 1;
                    }
                    candidates.push((sample, &text[begin..end]));
                }
            }
        }
    }
    let mut result = BookLanguageAnalysis {
        declared: declared.map(str::to_owned),
        detector: BOOK_ANALYSIS_DETECTOR.into(),
        ..Default::default()
    };
    let mut examined = BTreeSet::new();
    let mut languages = BTreeSet::new();
    for requested in [5, 12, MAX_SAMPLES] {
        let count = requested.min(candidates.len());
        for position in 0..count {
            if cancelled() {
                return Err(());
            }
            if result.samples_examined >= MAX_SAMPLES {
                break;
            }
            let index = if count <= 1 {
                0
            } else {
                position * (candidates.len() - 1) / (count - 1)
            };
            if !examined.insert(index) {
                continue;
            }
            result.samples_examined += 1;
            let mut language = detect(candidates[index].0, declared);
            if language.is_none() && result.samples_examined < MAX_SAMPLES {
                if cancelled() {
                    return Err(());
                }
                // An uncertain short sample gets additional source context,
                // never a metadata-only assignment or a discarded contradiction.
                result.samples_examined += 1;
                language = detect(candidates[index].1, declared);
            }
            if let Some(language) = language {
                languages.insert(language);
            } else {
                result.inconclusive_samples += 1;
            }
        }
        if result.inconclusive_samples == 0 && languages.len() == 1 {
            break;
        }
        if examined.len() == candidates.len() {
            break;
        }
    }
    result.languages = languages.into_iter().collect();
    // One inconclusive sample among otherwise unanimous conclusive ones does not
    // make the book uncertain; two or more, or any divergence, still do.
    if result.languages.len() == 1
        && result.inconclusive_samples <= MAX_TOLERATED_INCONCLUSIVE_SAMPLES
    {
        result.confirmed = result.languages.first().cloned();
    }
    Ok(result)
}

/// The passages of `text` read in a language other than the book's `main` one: (scalar range,
/// language base). Empty when the whole text is in the book language.
pub fn foreign_passages(
    text: &str,
    paragraph_ends: &[usize],
    main: Option<&str>,
    overrides: &[LanguageOverride],
    markup: &[LanguageSpan],
    chapter: usize,
    source_offset: usize,
) -> Vec<(usize, usize, String)> {
    let main_base = main.map(|tag| base(tag).to_ascii_lowercase());
    passages_with_markup(
        text,
        paragraph_ends,
        main,
        overrides,
        markup,
        chapter,
        source_offset,
        None,
    )
    .into_iter()
    .filter_map(|passage| {
        let language = base(passage.language.as_deref()?).to_ascii_lowercase();
        (Some(&language) != main_base.as_ref())
            .then(|| (passage.scalars.start, passage.scalars.end, language))
    })
    .collect()
}

/// Retains source order and coordinates; it never interleaves parallel translations.
pub fn passages(
    text: &str,
    paragraph_ends: &[usize],
    fallback: Option<&str>,
    overrides: &[LanguageOverride],
    chapter: usize,
    source_offset: usize,
    manual_language: Option<&str>,
) -> Vec<LanguagePassage> {
    passages_with_markup(
        text,
        paragraph_ends,
        fallback,
        overrides,
        &[],
        chapter,
        source_offset,
        manual_language,
    )
}

/// `passages` plus the languages the book's markup declares for ranges of `text` (same
/// coordinates as `overrides`: chapter scalars, `source_offset` being where `text` starts).
#[allow(clippy::too_many_arguments)]
pub fn passages_with_markup(
    text: &str,
    paragraph_ends: &[usize],
    fallback: Option<&str>,
    overrides: &[LanguageOverride],
    markup: &[LanguageSpan],
    chapter: usize,
    source_offset: usize,
    manual_language: Option<&str>,
) -> Vec<LanguagePassage> {
    let total = text.chars().count();
    let mut ends = paragraph_ends
        .iter()
        .copied()
        .filter(|end| *end > 0 && *end < total)
        .collect::<BTreeSet<_>>();
    let mut sentence_end = 0;
    for (_, sentence) in text.split_sentence_bound_indices() {
        sentence_end += sentence.chars().count();
        ends.insert(sentence_end);
    }
    ends.insert(total);
    for correction in overrides
        .iter()
        .filter(|value| value.chapter_index == chapter)
    {
        for absolute in [correction.start, correction.end] {
            if let Some(relative) = absolute
                .checked_sub(source_offset)
                .filter(|offset| *offset > 0 && *offset < total)
            {
                ends.insert(relative);
            }
        }
    }
    for span in markup {
        for absolute in [span.start, span.end] {
            if let Some(relative) = absolute
                .checked_sub(source_offset)
                .filter(|offset| *offset > 0 && *offset < total)
            {
                ends.insert(relative);
            }
        }
    }
    let boundaries = text
        .char_indices()
        .map(|(byte, _)| byte)
        .chain(std::iter::once(text.len()))
        .enumerate()
        .filter(|(scalar, _)| *scalar == 0 || ends.contains(scalar))
        .collect::<std::collections::BTreeMap<_, _>>();
    let mut result: Vec<LanguagePassage> = Vec::new();
    let mut start = 0;
    for end in ends {
        if end <= start {
            continue;
        }
        let bytes = boundaries[&start]..boundaries[&end];
        let language = overrides
            .iter()
            .rev()
            .find(|value| {
                value.chapter_index == chapter
                    && value.start <= start + source_offset
                    && value.end >= end + source_offset
            })
            .map(|value| value.language.clone())
            .or_else(|| manual_language.map(str::to_owned))
            .or_else(|| {
                // Innermost markup wins: spans arrive outer first.
                markup
                    .iter()
                    .rev()
                    .find(|span| {
                        span.start <= start + source_offset && span.end >= end + source_offset
                    })
                    .map(|span| span.language.clone())
            })
            .or_else(|| detect(&text[bytes.clone()], fallback))
            .or_else(|| {
                // A sentence too short to judge never inherits a foreign language from its
                // paragraph: the book's language wins whenever it is known.
                if fallback.is_some() {
                    return None;
                }
                let paragraph_start = paragraph_ends
                    .iter()
                    .copied()
                    .filter(|value| *value <= start)
                    .max()
                    .unwrap_or(0);
                let paragraph_end = paragraph_ends
                    .iter()
                    .copied()
                    .filter(|value| *value >= end)
                    .min()
                    .unwrap_or(total);
                detect(
                    &text[boundaries[&paragraph_start]..boundaries[&paragraph_end]],
                    fallback,
                )
            })
            .or_else(|| fallback.map(str::to_owned));
        if let Some(previous) = result.last_mut().filter(|value| value.language == language) {
            previous.bytes.end = bytes.end;
            previous.scalars.end = end;
        } else {
            result.push(LanguagePassage {
                bytes,
                scalars: start..end,
                language,
            });
        }
        start = end;
    }
    for index in 0..result.len() {
        if result[index].language.is_none() && !informative(&text[result[index].bytes.clone()]) {
            // A short heading belongs to the following informative passage;
            // trailing punctuation belongs to the preceding passage.
            result[index].language = result[index + 1..]
                .iter()
                .find_map(|value| value.language.clone())
                .or_else(|| {
                    result[..index]
                        .iter()
                        .rev()
                        .find_map(|value| value.language.clone())
                });
        }
    }
    result
}

/// Legacy and versioned selections expose the same localized recovery contract.
pub fn mismatch_message(language: &str, model: &str, message: &str) -> String {
    let context = serde_json::json!({"language": language, "model_id": model});
    format!("{message} [[tts_language_mismatch_v1]]{context}[[/tts_language_mismatch_v1]]")
}

/// Whether a selection can speak `language`: a catalog model speaks only its own languages;
/// a selection without a catalog model (system voice, Edge) is not language-bound here.
pub fn selection_supports_language(
    selection: &crate::tts_preferences::TtsSelection,
    language: &str,
) -> bool {
    selection
        .model_id
        .as_deref()
        .and_then(crate::model_catalog::model_by_id)
        .map(|model| {
            model
                .languages
                .iter()
                .any(|value| value.eq_ignore_ascii_case(base(language)))
        })
        .unwrap_or(true)
}

/// Use a configured language-compatible secondary directly, without recording a failure.
pub fn preferences_for_language(
    preferences: &crate::tts_preferences::TtsPreferences,
    language: Option<&str>,
) -> crate::tts_preferences::TtsPreferences {
    let Some(language) = language else {
        return preferences.clone();
    };
    let supports = |selection: &crate::tts_preferences::TtsSelection| {
        selection_supports_language(selection, language)
    };
    // The plan's voice for this language wins over the book voice, even when the book voice
    // could technically speak it.
    if let Some(voice) = preferences
        .language_voices
        .get(&base(language).to_ascii_lowercase())
    {
        return crate::tts_preferences::TtsPreferences {
            primary: voice.clone(),
            secondary: None,
            language_voices: Default::default(),
            ..preferences.clone()
        };
    }
    if supports(&preferences.primary) {
        return preferences.clone();
    }
    if let Some(secondary) = preferences
        .secondary
        .as_ref()
        .filter(|selection| supports(selection))
    {
        return crate::tts_preferences::TtsPreferences {
            footnote_narration: preferences.footnote_narration,
            silence_trim: preferences.silence_trim,
            punctuation_narration: preferences.punctuation_narration,
            language_voices: Default::default(),
            primary: secondary.clone(),
            secondary: None,
            policy_version: preferences.policy_version,
            allow_online_fallback: preferences.allow_online_fallback,
        };
    }
    preferences.clone()
}

#[path = "language_decision.rs"]
pub mod decision;
#[path = "language_profile.rs"]
pub mod profile;

#[cfg(test)]
#[path = "language_tests.rs"]
mod tests;
