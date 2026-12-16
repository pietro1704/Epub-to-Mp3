//! Book-numbered chapter range parsing, formatting and picker labels shared by
//! every client (iOS, macOS, Flutter, web and CLI; card CHAPTER-RANGE-BOOK-NUMBERING).
//!
//! User-facing chapter numbers always follow the book's own 1-based numbering
//! (including nested chapters such as `2.1`). Zero-based internal source
//! positions stay on the Rust/engine side and never appear in formatted text or
//! accepted UI range input.
use serde::{Deserialize, Serialize};
use unicode_normalization::{char::is_combining_mark, UnicodeNormalization};

/// Minimal chapter metadata needed to number, format and resolve a typed range.
#[derive(Debug, Clone, Default, PartialEq, Eq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChapterRangeChapter {
    #[serde(default)]
    pub index: Option<String>,
    #[serde(default)]
    pub name: Option<String>,
    #[serde(default)]
    pub level: u32,
}

/// One picker entry, carrying both the internal 0-based `position` and the
/// user-facing 1-based book `number` and `label`.
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ChapterRangeOption {
    pub position: usize,
    pub number: String,
    pub title: String,
    pub level: u32,
    pub label: String,
}

/// Parsed user-typed chapter range.
#[derive(Debug, Clone, PartialEq, Eq)]
pub enum TypedChapterRange {
    /// Blank input selects every chapter of the book.
    All,
    /// Inclusive 0-based source positions plus the canonical book-numbered text.
    Range {
        start: usize,
        end: usize,
        text: String,
    },
}

/// Failure when parsing or formatting a book-numbered chapter range.
#[derive(Debug, Clone, PartialEq, Eq, thiserror::Error)]
pub enum TypedChapterRangeError {
    #[error("chapter range '{input}' is invalid; use book chapter numbers like '1' or '1-2.1'")]
    Malformed { input: String },
    #[error("chapter numbers follow the book starting at 1; 0-based positions are not accepted")]
    ZeroBasedNotAllowed,
    #[error("chapter '{selector}' matches no chapter in this book")]
    StartNotFound { selector: String },
    #[error("chapter '{selector}' matches no chapter at or after '{start}'")]
    EndNotFound { selector: String, start: String },
    #[error("chapter range positions ({start}..={end}) are out of bounds for {count} chapter(s)")]
    OutOfBounds {
        start: usize,
        end: usize,
        count: usize,
    },
    #[error("chapter selector '{selector}' requires the book's chapter list")]
    ChaptersRequired { selector: String },
}

/// The user-facing book number for one chapter: its own non-empty index (`1`, `2.1`),
/// or its 1-based position when the book did not supply one.
pub fn chapter_book_number(index: Option<&str>, position: usize) -> String {
    match index.map(str::trim).filter(|value| !value.is_empty()) {
        Some(value) => value.to_owned(),
        None => (position + 1).to_string(),
    }
}

/// Picker options for `chapters` in source order, always using book numbering.
pub fn chapter_range_options(chapters: &[ChapterRangeChapter]) -> Vec<ChapterRangeOption> {
    chapters
        .iter()
        .enumerate()
        .map(|(position, chapter)| {
            let number = chapter_book_number(chapter.index.as_deref(), position);
            let title = chapter.name.as_deref().unwrap_or("").trim().to_owned();
            let label = if title.is_empty() {
                number.clone()
            } else {
                format!("{number} {title}")
            };
            ChapterRangeOption {
                position,
                number,
                title,
                level: chapter.level,
                label,
            }
        })
        .collect()
}

/// Canonical range text for inclusive 0-based positions `start..=end` using book numbers.
pub fn format_chapter_range(
    chapters: &[ChapterRangeChapter],
    start: usize,
    end: usize,
) -> Result<String, TypedChapterRangeError> {
    if start > end || end >= chapters.len() {
        return Err(TypedChapterRangeError::OutOfBounds {
            start,
            end,
            count: chapters.len(),
        });
    }
    let start_number = chapter_book_number(chapters[start].index.as_deref(), start);
    let end_number = chapter_book_number(chapters[end].index.as_deref(), end);
    Ok(if start == end {
        start_number
    } else {
        format!("{start_number}-{end_number}")
    })
}

/// Parse a user-typed chapter range (`""`, `"1"`, `"2.1"`, `"1-2.1"`, `"2.1..3"`)
/// into inclusive 0-based source positions and canonical book-numbered text.
pub fn parse_typed_chapter_range(
    chapters: &[ChapterRangeChapter],
    text: &str,
) -> Result<TypedChapterRange, TypedChapterRangeError> {
    let trimmed = text.trim();
    if trimmed.is_empty() {
        return Ok(TypedChapterRange::All);
    }
    // A hyphen can belong to a title ("Pós-guerra"): the whole text is tried as one chapter before
    // it is split into a range. "1-3", "2.1-2.4" and "Título A - Título B" match no single chapter.
    if !chapters.is_empty() && !trimmed.contains("..") {
        let options = chapter_range_options(chapters);
        let numeric = options.iter().any(|option| {
            option
                .number
                .chars()
                .next()
                .is_some_and(|ch| ch.is_ascii_digit())
        });
        if let Some(position) = resolve_bound(&options, trimmed, 0, Bound::Start, numeric) {
            if trimmed.contains(['-', '\u{2013}', '\u{2014}']) {
                let text = format_chapter_range(chapters, position, position)?;
                return Ok(TypedChapterRange::Range {
                    start: position,
                    end: position,
                    text,
                });
            }
        }
    }
    let (start_token, end_token) = split_typed_range(trimmed)?;
    reject_zero_based(start_token)?;
    if let Some(end_token) = end_token {
        reject_zero_based(end_token)?;
    }

    if chapters.is_empty() {
        return parse_without_chapter_list(start_token, end_token);
    }

    let options = chapter_range_options(chapters);
    let has_numeric_book_numbers = options.iter().any(|option| {
        option
            .number
            .chars()
            .next()
            .is_some_and(|ch| ch.is_ascii_digit())
    });
    let first = resolve_bound(
        &options,
        start_token,
        0,
        Bound::Start,
        has_numeric_book_numbers,
    )
    .ok_or_else(|| TypedChapterRangeError::StartNotFound {
        selector: start_token.to_owned(),
    })?;
    let end_selector = end_token.unwrap_or(start_token);
    let last = resolve_bound(
        &options,
        end_selector,
        first,
        Bound::End,
        has_numeric_book_numbers,
    )
    .ok_or_else(|| TypedChapterRangeError::EndNotFound {
        selector: end_selector.to_owned(),
        start: start_token.to_owned(),
    })?;
    let canonical = format_chapter_range(chapters, first, last)?;
    Ok(TypedChapterRange::Range {
        start: first,
        end: last,
        text: canonical,
    })
}

fn split_typed_range(trimmed: &str) -> Result<(&str, Option<&str>), TypedChapterRangeError> {
    if let Some((start, rest)) = trimmed.split_once("..") {
        if rest.contains("..") {
            return Err(TypedChapterRangeError::Malformed {
                input: trimmed.to_owned(),
            });
        }
        let start = start.trim();
        let end = rest.trim();
        if start.is_empty() || end.is_empty() {
            return Err(TypedChapterRangeError::Malformed {
                input: trimmed.to_owned(),
            });
        }
        return Ok((start, Some(end)));
    }
    let mut parts = trimmed.split(['-', '\u{2013}', '\u{2014}']);
    let first = parts.next().unwrap_or("").trim();
    let second = parts.next().map(str::trim);
    if parts.next().is_some() {
        return Err(TypedChapterRangeError::Malformed {
            input: trimmed.to_owned(),
        });
    }
    match second {
        None => Ok((first, None)),
        Some(end) if !first.is_empty() && !end.is_empty() => Ok((first, Some(end))),
        Some(_) => Err(TypedChapterRangeError::Malformed {
            input: trimmed.to_owned(),
        }),
    }
}

fn reject_zero_based(token: &str) -> Result<(), TypedChapterRangeError> {
    let lower = token.to_ascii_lowercase();
    if lower.starts_with("position:") {
        return Err(TypedChapterRangeError::ZeroBasedNotAllowed);
    }
    if token.chars().all(|ch| ch.is_ascii_digit()) && token.parse::<usize>().ok() == Some(0) {
        return Err(TypedChapterRangeError::ZeroBasedNotAllowed);
    }
    Ok(())
}

fn parse_without_chapter_list(
    start_token: &str,
    end_token: Option<&str>,
) -> Result<TypedChapterRange, TypedChapterRangeError> {
    let parse_one = |token: &str| -> Result<usize, TypedChapterRangeError> {
        if token.contains('.')
            && token
                .split('.')
                .all(|part| !part.is_empty() && part.chars().all(|c| c.is_ascii_digit()))
        {
            return Err(TypedChapterRangeError::ChaptersRequired {
                selector: token.to_owned(),
            });
        }
        if !token.chars().all(|ch| ch.is_ascii_digit()) {
            return Err(TypedChapterRangeError::Malformed {
                input: token.to_owned(),
            });
        }
        let value = token
            .parse::<usize>()
            .map_err(|_| TypedChapterRangeError::Malformed {
                input: token.to_owned(),
            })?;
        if value == 0 {
            return Err(TypedChapterRangeError::ZeroBasedNotAllowed);
        }
        if value > i32::MAX as usize {
            return Err(TypedChapterRangeError::Malformed {
                input: token.to_owned(),
            });
        }
        Ok(value)
    };
    let start_num = parse_one(start_token)?;
    let end_num = match end_token {
        Some(end_token) => parse_one(end_token)?,
        None => start_num,
    };
    if end_num < start_num {
        return Err(TypedChapterRangeError::EndNotFound {
            selector: end_token.unwrap_or(start_token).to_owned(),
            start: start_token.to_owned(),
        });
    }
    let text = if start_num == end_num {
        start_num.to_string()
    } else {
        format!("{start_num}-{end_num}")
    };
    Ok(TypedChapterRange::Range {
        start: start_num - 1,
        end: end_num - 1,
        text,
    })
}

#[derive(Clone, Copy, PartialEq, Eq)]
enum Bound {
    Start,
    End,
}

fn resolve_bound(
    options: &[ChapterRangeOption],
    selector: &str,
    from: usize,
    bound: Bound,
    has_numeric_book_numbers: bool,
) -> Option<usize> {
    if let Some(position) = options.iter().position(|option| option.number == selector) {
        return (position >= from).then_some(position);
    }
    let prefix = format!("{selector}.");
    let mut subchapters = options
        .iter()
        .filter(|option| option.number.starts_with(&prefix))
        .map(|option| option.position);
    let parent = match bound {
        Bound::Start => subchapters.next(),
        Bound::End => subchapters.last(),
    };
    if let Some(position) = parent {
        return (position >= from).then_some(position);
    }
    let normalized = normalize_selector(selector);
    if normalized.chars().any(char::is_alphabetic) {
        return options
            .iter()
            .skip(from)
            .find(|option| normalize_selector(&option.title).contains(&normalized))
            .map(|option| option.position);
    }
    if !has_numeric_book_numbers && selector.chars().all(|ch| ch.is_ascii_digit()) {
        if let Ok(ordinal) = selector.parse::<usize>() {
            if (1..=options.len()).contains(&ordinal) {
                let position = ordinal - 1;
                return (position >= from).then_some(position);
            }
        }
    }
    None
}

fn normalize_selector(value: &str) -> String {
    value
        .nfkd()
        .filter(|ch| !is_combining_mark(*ch))
        .flat_map(char::to_lowercase)
        .collect::<String>()
        .trim()
        .to_owned()
}

/// JSON request for [`chapter_range_json`]:
/// - Pass `from` / `to` (0-based positions) to format a picker selection into book-numbered text.
/// - Pass `text` to parse a typed range into 0-based positions and canonical book-numbered text.
/// - Pass `all: true` (or omit `text`/`from`/`to`) to obtain the "all chapters" state and options.
#[derive(Debug, Clone, Default, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChapterRangeJsonRequest {
    #[serde(default)]
    pub chapters: Vec<ChapterRangeChapter>,
    #[serde(default)]
    pub text: Option<String>,
    #[serde(default)]
    pub from: Option<usize>,
    #[serde(default)]
    pub to: Option<usize>,
    #[serde(default)]
    pub all: Option<bool>,
}

/// JSON response for [`chapter_range_json`].
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ChapterRangeJsonResponse {
    pub all: bool,
    pub start: Option<usize>,
    pub end: Option<usize>,
    pub text: String,
    pub error: Option<String>,
    pub options: Vec<ChapterRangeOption>,
}

/// Shared JSON entrypoint for FFI and WASM clients.
pub fn chapter_range_json(request_json: &str) -> Result<String, serde_json::Error> {
    let request: ChapterRangeJsonRequest = serde_json::from_str(request_json)?;
    let options = chapter_range_options(&request.chapters);
    let response = if request.all == Some(true) {
        ChapterRangeJsonResponse {
            all: true,
            start: None,
            end: None,
            text: String::new(),
            error: None,
            options,
        }
    } else if request.from.is_some() || request.to.is_some() {
        let start = request.from.or(request.to).unwrap_or(0);
        let end = request.to.or(request.from).unwrap_or(start);
        match format_chapter_range(&request.chapters, start, end) {
            Ok(text) => ChapterRangeJsonResponse {
                all: false,
                start: Some(start),
                end: Some(end),
                text,
                error: None,
                options,
            },
            Err(error) => ChapterRangeJsonResponse {
                all: false,
                start: None,
                end: None,
                text: String::new(),
                error: Some(error.to_string()),
                options,
            },
        }
    } else if let Some(text) = request.text.as_deref() {
        match parse_typed_chapter_range(&request.chapters, text) {
            Ok(TypedChapterRange::All) => ChapterRangeJsonResponse {
                all: true,
                start: None,
                end: None,
                text: String::new(),
                error: None,
                options,
            },
            Ok(TypedChapterRange::Range { start, end, text }) => ChapterRangeJsonResponse {
                all: false,
                start: Some(start),
                end: Some(end),
                text,
                error: None,
                options,
            },
            Err(error) => ChapterRangeJsonResponse {
                all: false,
                start: None,
                end: None,
                text: text.trim().to_owned(),
                error: Some(error.to_string()),
                options,
            },
        }
    } else {
        ChapterRangeJsonResponse {
            all: true,
            start: None,
            end: None,
            text: String::new(),
            error: None,
            options,
        }
    };
    serde_json::to_string(&response)
}
