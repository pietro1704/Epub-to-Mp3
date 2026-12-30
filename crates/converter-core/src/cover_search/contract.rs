//! The JSON contract every client calls. Requests block, so clients call it off the UI thread.
use super::fetch::{self, FetchError};
use super::{images, query, ranking, sources, CoverCandidate, CoverSource};
use base64::Engine as _;
use serde::Deserialize;
use serde_json::json;
use std::path::{Path, PathBuf};
use url::Url;

const MAX_ANSWER_BYTES: u64 = 2 * 1024 * 1024;
const DEFAULT_EDGE: u32 = 1000;

#[derive(Deserialize)]
#[serde(
    tag = "action",
    rename_all = "camelCase",
    rename_all_fields = "camelCase"
)]
enum Request {
    /// The search text to show and the sources to query.
    Plan {
        #[serde(default)]
        title: String,
        #[serde(default)]
        author: Option<String>,
        #[serde(default)]
        file_name: String,
    },
    /// One source, so results show as they arrive and one failure stays alone.
    Search {
        source: CoverSource,
        query: String,
        #[serde(default)]
        book_path: Option<PathBuf>,
    },
    /// Orders everything found so far; `picked` keeps the user's own choice selected.
    Rank {
        query: String,
        candidates: Vec<CoverCandidate>,
        #[serde(default)]
        picked: Option<String>,
    },
    /// A candidate (`url`) or a picture the user chose (`path`), validated and bounded.
    Image {
        #[serde(default)]
        url: Option<String>,
        #[serde(default)]
        path: Option<PathBuf>,
        #[serde(default)]
        book_path: Option<PathBuf>,
        #[serde(default)]
        max_edge: Option<u32>,
    },
}

/// Answers one request. An unreachable or broken source is part of the answer
/// (`"error": "offline" | "limited" | "failed"`); only a malformed request fails.
pub fn cover_search_json(request: &str) -> Result<String, String> {
    answer(request, fetch::get)
}

pub(super) fn answer(
    request: &str,
    mut get: impl FnMut(&Url, u64) -> Result<Vec<u8>, FetchError>,
) -> Result<String, String> {
    let request: Request = serde_json::from_str(request)
        .map_err(|error| format!("invalid cover search request: {error}"))?;
    let reply = match request {
        Request::Plan {
            title,
            author,
            file_name,
        } => json!({
            "query": query::cover_query(&title, author.as_deref().unwrap_or(""), &file_name),
            "sources": [CoverSource::Book, CoverSource::Itunes, CoverSource::OpenLibrary, CoverSource::GoogleBooks],
        }),
        Request::Search {
            source,
            query,
            book_path,
        } => match search(source, &query, book_path.as_deref(), &mut get) {
            Ok(candidates) => json!({ "candidates": candidates, "error": null }),
            Err(error) => json!({ "candidates": [], "error": error.code() }),
        },
        Request::Rank {
            query,
            candidates,
            picked,
        } => {
            let (candidates, recommended) = ranking::rank(&query, candidates);
            let selected = picked
                .filter(|id| candidates.iter().any(|c| &c.id == id))
                .or_else(|| recommended.clone());
            json!({ "candidates": candidates, "recommended": recommended, "selected": selected })
        }
        Request::Image {
            url,
            path,
            book_path,
            max_edge,
        } => {
            let edge = max_edge.unwrap_or(DEFAULT_EDGE).clamp(64, 2048);
            match image_bytes(
                url.as_deref(),
                path.as_deref(),
                book_path.as_deref(),
                &mut get,
            )
            .and_then(|bytes| images::bounded_jpeg(&bytes, edge).map_err(|_| "invalid"))
            {
                Ok((jpeg, width, height)) => json!({
                    "imageBase64": base64::engine::general_purpose::STANDARD.encode(jpeg),
                    "width": width,
                    "height": height,
                    "error": null,
                }),
                Err(code) => json!({ "imageBase64": null, "error": code }),
            }
        }
    };
    Ok(reply.to_string())
}

fn search(
    source: CoverSource,
    text: &str,
    book: Option<&Path>,
    get: &mut impl FnMut(&Url, u64) -> Result<Vec<u8>, FetchError>,
) -> Result<Vec<CoverCandidate>, FetchError> {
    if source == CoverSource::Book {
        return Ok(book.map(images::book_candidates).unwrap_or_default());
    }
    for variant in query::query_variants(text) {
        let url = sources::search_url(source, &variant).ok_or(FetchError::Failed)?;
        let body = get(&url, MAX_ANSWER_BYTES)?;
        let found = sources::parse_results(source, &body).map_err(|_| FetchError::Failed)?;
        if !found.is_empty() {
            return Ok(found);
        }
    }
    Ok(Vec::new())
}

fn image_bytes(
    url: Option<&str>,
    path: Option<&Path>,
    book: Option<&Path>,
    get: &mut impl FnMut(&Url, u64) -> Result<Vec<u8>, FetchError>,
) -> Result<Vec<u8>, &'static str> {
    if let Some(path) = path {
        return images::file_bytes(path).map_err(|_| "invalid");
    }
    let url = url.ok_or("invalid")?;
    if url.starts_with("book:") {
        let book = book.ok_or("invalid")?;
        return images::book_image_bytes(book, url).map_err(|_| "invalid");
    }
    let url = Url::parse(url)
        .ok()
        .filter(fetch::is_allowed)
        .ok_or("invalid")?;
    get(&url, images::MAX_IMAGE_BYTES).map_err(FetchError::code)
}

#[cfg(test)]
#[path = "tests.rs"]
mod tests;
