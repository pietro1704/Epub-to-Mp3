//! Bounded, platform-independent EPUB reader documents and presentation.
//! Only this module produces markup that embedded clients may render.
pub mod continuous;
mod css;
mod layout;
mod markup;
mod matches;
mod resources;
mod text_axis;
mod types;

pub use types::*;

pub const MAX_EPUB_BYTES: usize = 100 * 1024 * 1024;
pub const MAX_CHAPTER_BYTES: usize = 2 * 1024 * 1024;
pub const MAX_CSS_BYTES: usize = 256 * 1024;
pub const MAX_OUTPUT_BYTES: usize = 32 * 1024 * 1024;
pub const MAX_NODES: usize = 50_000;
pub const MAX_DEPTH: usize = 128;
pub const MAX_MATCHES: usize = 10_000;

#[derive(Debug, thiserror::Error)]
pub enum ReaderError {
    #[error("Reader {kind} exceeds limit of {limit}")]
    Limit { kind: &'static str, limit: usize },
    #[error("Invalid reader input: {0}")]
    Invalid(String),
    #[error(transparent)]
    Epub(#[from] crate::epub::EpubError),
    #[error(transparent)]
    Archive(#[from] zip::result::ZipError),
    #[error(transparent)]
    Io(#[from] std::io::Error),
}
pub(crate) type Result<T> = std::result::Result<T, ReaderError>;

pub(crate) fn bounded(actual: usize, limit: usize, kind: &'static str) -> Result<()> {
    if actual > limit {
        Err(ReaderError::Limit { kind, limit })
    } else {
        Ok(())
    }
}

pub fn inspect_epub_json(bytes: &[u8]) -> Result<String> {
    encode(&resources::inspect(bytes)?)
}

pub fn chapter_json(request: &str) -> Result<String> {
    bounded(request.len(), MAX_CHAPTER_BYTES * 4, "request bytes")?;
    let request: ChapterRequest =
        serde_json::from_str(request).map_err(|error| ReaderError::Invalid(error.to_string()))?;
    encode(&render_chapter(request)?)
}

/// The narrated passage and the pages it paints, for a follow update that keeps the layout.
/// Pages come with their index; the client swaps just those and never re-reads the chapter.
pub fn audio_pages_json(request: &str) -> Result<String> {
    bounded(request.len(), MAX_CHAPTER_BYTES * 4, "request bytes")?;
    let request: ChapterRequest =
        serde_json::from_str(request).map_err(|error| ReaderError::Invalid(error.to_string()))?;
    let chapter = render_chapter(request)?;
    let pages: Vec<_> = match &chapter.audio_match {
        Some(found) => chapter
            .pages
            .iter()
            .enumerate()
            .filter(|(_, page)| page.end > found.start && page.start < found.end.max(found.start + 1))
            .map(|(index, page)| {
                serde_json::json!({"index": index, "html": page.html, "start": page.start, "end": page.end})
            })
            .collect(),
        None => Vec::new(),
    };
    encode(&serde_json::json!({"version": 1, "audioMatch": chapter.audio_match, "pages": pages}))
}

pub fn render_chapter(request: ChapterRequest) -> Result<ReaderChapter> {
    if request.version != 1 {
        return Err(ReaderError::Invalid("Unsupported reader version".into()));
    }
    bounded(request.text.len(), MAX_CHAPTER_BYTES, "fallback text bytes")?;
    bounded(request.search_text.len(), 4096, "search bytes")?;
    bounded(request.audio_text.len(), 64 * 1024, "audio text bytes")?;
    #[cfg(test)]
    CHAPTER_LAYOUTS.with(|count| count.set(count.get() + 1));
    let stylesheet = request.css.as_deref().unwrap_or("");
    let document = match request
        .html
        .as_deref()
        .filter(|html| !html.trim().is_empty())
    {
        Some(html) => markup::sanitize(html, stylesheet)?,
        None => markup::fallback(&request.text, stylesheet)?,
    };
    layout::build(document, &request)
}

fn encode(value: &impl serde::Serialize) -> Result<String> {
    let json =
        serde_json::to_string(value).map_err(|error| ReaderError::Invalid(error.to_string()))?;
    bounded(json.len(), MAX_OUTPUT_BYTES, "serialized output bytes")?;
    Ok(json)
}

/// Chapter documents parsed and laid out on this thread, for the cost tests.
#[cfg(test)]
thread_local! {
    pub(crate) static CHAPTER_LAYOUTS: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

#[cfg(test)]
mod tests;
