//! Keyless catalog requests and their answers.
use super::{CoverCandidate, CoverSource};
use serde_json::Value;
use url::Url;

const RESULT_LIMIT: &str = "12";

/// The request for one online source; `None` for covers read from the book.
pub(super) fn search_url(source: CoverSource, query: &str) -> Option<Url> {
    let (base, parameters): (&str, Vec<(&str, &str)>) = match source {
        CoverSource::Book => return None,
        CoverSource::OpenLibrary => (
            "https://openlibrary.org/search.json",
            vec![
                ("q", query),
                ("limit", RESULT_LIMIT),
                ("fields", "key,title,author_name,cover_i"),
            ],
        ),
        CoverSource::Itunes => (
            "https://itunes.apple.com/search",
            vec![
                ("term", query),
                ("media", "ebook"),
                ("entity", "ebook"),
                ("limit", RESULT_LIMIT),
            ],
        ),
    };
    Url::parse_with_params(base, parameters).ok()
}

fn text(value: &Value) -> String {
    value.as_str().unwrap_or_default().trim().to_owned()
}

fn joined(value: &Value) -> String {
    value
        .as_array()
        .into_iter()
        .flatten()
        .filter_map(Value::as_str)
        .collect::<Vec<_>>()
        .join(", ")
}

fn candidate(
    source: CoverSource,
    title: &Value,
    author: String,
    thumbnail: String,
    image: String,
) -> CoverCandidate {
    CoverCandidate {
        id: image.clone(),
        source,
        title: text(title),
        author,
        thumbnail,
        image,
    }
}

/// Candidates with a cover in one source's answer. An answer of another shape is an error.
pub(super) fn parse_results(
    source: CoverSource,
    body: &[u8],
) -> Result<Vec<CoverCandidate>, String> {
    let json: Value = serde_json::from_slice(body).map_err(|error| error.to_string())?;
    let list = |key: &str| json[key].as_array().cloned().unwrap_or_default();
    if !json.is_object() {
        return Err("unexpected answer".into());
    }
    let found = match source {
        CoverSource::Book => Vec::new(),
        CoverSource::OpenLibrary => list("docs")
            .iter()
            .filter_map(|book| {
                let id = book["cover_i"].as_u64().filter(|id| *id > 0)?;
                let url = |size: &str| {
                    format!("https://covers.openlibrary.org/b/id/{id}-{size}.jpg?default=false")
                };
                Some(candidate(
                    source,
                    &book["title"],
                    joined(&book["author_name"]),
                    url("M"),
                    url("L"),
                ))
            })
            .collect(),
        CoverSource::Itunes => list("results")
            .iter()
            .filter_map(|book| {
                let art = book["artworkUrl100"].as_str()?;
                let sized = |size: &str| art.replace("100x100bb", size);
                Some(candidate(
                    source,
                    &book["trackName"],
                    text(&book["artistName"]),
                    sized("300x300bb"),
                    sized("1200x1200bb"),
                ))
            })
            .collect(),
    };
    Ok(found)
}
