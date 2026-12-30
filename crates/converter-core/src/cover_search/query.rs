//! Turns dirty title, author and file name metadata into search text.
use std::path::Path;
use unicode_normalization::{char::is_combining_mark, UnicodeNormalization};

const MAX_QUERY_TOKENS: usize = 12;
const NOISE: [&str; 9] = [
    "zlibrary", "zlib", "libgen", "1lib", "epub", "pdf", "mobi", "azw3", "retail",
];

/// Lower-case letters and digits without accents, for comparisons only.
pub(super) fn fold(text: &str) -> Vec<String> {
    text.nfd()
        .filter(|c| !is_combining_mark(*c))
        .collect::<String>()
        .to_lowercase()
        .split(|c: char| !c.is_alphanumeric())
        .filter(|token| !token.is_empty())
        .map(str::to_owned)
        .collect()
}

/// Words of `text` without brackets, separators and download-site noise.
fn words(text: &str) -> Vec<String> {
    let mut depth = 0usize;
    let visible: String = text
        .chars()
        .map(|c| match c {
            '(' | '[' | '{' => {
                depth += 1;
                ' '
            }
            ')' | ']' | '}' => {
                depth = depth.saturating_sub(1);
                ' '
            }
            _ if depth > 0 => ' ',
            '_' | '.' | ',' | ';' | ':' | '-' | '–' | '—' | '+' | '/' | '\\' => ' ',
            _ => c,
        })
        .collect();
    let mut words: Vec<String> = Vec::new();
    for word in visible.split_whitespace() {
        let lower = word.to_lowercase();
        // "z library" and "z lib" arrive split once separators are gone.
        if (lower == "library" || lower == "lib")
            && words.last().is_some_and(|w| w.eq_ignore_ascii_case("z"))
        {
            words.pop();
            continue;
        }
        if !NOISE.contains(&lower.as_str()) {
            words.push(word.to_owned());
        }
    }
    words
}

fn is_unknown_author(author: &str) -> bool {
    matches!(
        fold(author).join(" ").as_str(),
        "" | "unknown" | "unknown author" | "desconhecido" | "autor desconhecido"
    )
}

/// The search text offered to the user, from the title (or the file name) and the author.
pub(super) fn cover_query(title: &str, author: &str, file_name: &str) -> String {
    let mut query = words(title);
    if query.is_empty() {
        let stem = Path::new(file_name)
            .file_stem()
            .and_then(|stem| stem.to_str())
            .unwrap_or_default();
        query = words(stem);
    }
    if !is_unknown_author(author) {
        let known: Vec<String> = query.iter().flat_map(|word| fold(word)).collect();
        for word in words(author) {
            if fold(&word).iter().any(|token| !known.contains(token)) {
                query.push(word);
            }
        }
    }
    query.truncate(MAX_QUERY_TOKENS);
    query.join(" ")
}

/// The query followed by shorter prefixes, tried in order while a source finds nothing:
/// dirty metadata usually carries its noise at the end.
pub(super) fn query_variants(query: &str) -> Vec<String> {
    let words: Vec<&str> = query.split_whitespace().take(MAX_QUERY_TOKENS).collect();
    let mut variants = Vec::new();
    for length in [words.len(), (words.len() * 2 / 3).max(3), 3] {
        let variant = words[..length.min(words.len())].join(" ");
        if !variant.is_empty() && !variants.contains(&variant) {
            variants.push(variant);
        }
    }
    variants
}
