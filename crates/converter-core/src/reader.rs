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
    validate(&request)?;
    let (audio_match, pages) = FOLLOWED.with(|cached| -> Result<_> {
        let mut cached = cached.borrow_mut();
        if !cached
            .as_ref()
            .is_some_and(|(key, _)| key.matches(&request))
        {
            // Drop the previous chapter before laying out the next one.
            *cached = None;
            let layout = layout::follow(document(&request)?, &request)?;
            *cached = Some((FollowKey::of(&request), layout));
        }
        let (_, layout) = cached.as_ref().expect("laid out above");
        layout::audio_pages(layout, &request)
    })?;
    let pages: Vec<_> = pages
        .into_iter()
        .map(|(index, page)| {
            serde_json::json!({"index": index, "html": page.html, "start": page.start, "end": page.end})
        })
        .collect();
    encode(&serde_json::json!({"version": 1, "audioMatch": audio_match, "pages": pages}))
}

/// Everything in a chapter request except the narration: equal keys lay the chapter out alike.
struct FollowKey {
    html: Option<String>,
    text: String,
    css: Option<String>,
    preferences: [u64; 3],
    search_text: String,
    highlights: Vec<[usize; 2]>,
}

impl FollowKey {
    fn of(request: &ChapterRequest) -> Self {
        Self {
            html: request.html.clone(),
            text: request.text.clone(),
            css: request.css.clone(),
            preferences: Self::preferences(request),
            search_text: request.search_text.clone(),
            highlights: request.highlights.clone(),
        }
    }

    fn preferences(request: &ChapterRequest) -> [u64; 3] {
        let preferences = &request.preferences;
        [
            preferences.font_scale.to_bits(),
            preferences.line_height.to_bits(),
            preferences.width_rem.to_bits(),
        ]
    }

    fn matches(&self, request: &ChapterRequest) -> bool {
        self.preferences == Self::preferences(request)
            && self.html == request.html
            && self.text == request.text
            && self.css == request.css
            && self.search_text == request.search_text
            && self.highlights == request.highlights
    }
}

thread_local! {
    /// The last chapter a narration update laid out: follow updates repeat it sentence after sentence.
    static FOLLOWED: std::cell::RefCell<Option<(FollowKey, layout::Followed)>> =
        const { std::cell::RefCell::new(None) };
}

pub fn render_chapter(request: ChapterRequest) -> Result<ReaderChapter> {
    validate(&request)?;
    layout::build(document(&request)?, &request)
}

fn validate(request: &ChapterRequest) -> Result<()> {
    if request.version != 1 {
        return Err(ReaderError::Invalid("Unsupported reader version".into()));
    }
    bounded(request.text.len(), MAX_CHAPTER_BYTES, "fallback text bytes")?;
    bounded(request.search_text.len(), 4096, "search bytes")?;
    bounded(request.audio_text.len(), 64 * 1024, "audio text bytes")
}

fn document(request: &ChapterRequest) -> Result<markup::Document> {
    #[cfg(test)]
    CHAPTER_LAYOUTS.with(|count| count.set(count.get() + 1));
    let stylesheet = request.css.as_deref().unwrap_or("");
    match request
        .html
        .as_deref()
        .filter(|html| !html.trim().is_empty())
    {
        Some(html) => markup::sanitize(html, stylesheet),
        None => markup::fallback(&request.text, stylesheet),
    }
}

fn encode(value: &impl serde::Serialize) -> Result<String> {
    let json =
        serde_json::to_string(value).map_err(|error| ReaderError::Invalid(error.to_string()))?;
    bounded(json.len(), MAX_OUTPUT_BYTES, "serialized output bytes")?;
    Ok(json)
}

#[cfg(test)]
thread_local! {
    /// Chapter documents parsed and laid out on this thread, for the cost tests.
    pub(crate) static CHAPTER_LAYOUTS: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

#[cfg(test)]
mod tests;
