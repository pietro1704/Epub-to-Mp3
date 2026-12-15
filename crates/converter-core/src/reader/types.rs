use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ReaderBook {
    pub book_title: String,
    pub book_author: String,
    pub language: Option<String>,
    pub chapters: Vec<SourceChapter>,
    /// The declared contents, nested as the book declares them.
    pub toc: Vec<ReaderTocEntry>,
}

/// One entry of the book's contents. It points at a chapter by the same hierarchical `index` the
/// chapters carry, and at a place inside that chapter by `fragment` (see the chapter `anchors`).
#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ReaderTocEntry {
    pub title: String,
    pub level: u32,
    /// `None` when the entry leads to no chapter of this book.
    #[serde(skip_serializing_if = "Option::is_none")]
    pub chapter_index: Option<String>,
    #[serde(skip_serializing_if = "Option::is_none")]
    pub fragment: Option<String>,
    pub children: Vec<ReaderTocEntry>,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct SourceChapter {
    pub index: String,
    pub name: String,
    pub source_path: String,
    pub level: u32,
    pub text: String,
    pub html: String,
    pub css: String,
    /// Where each TOC fragment of this file sits on `text`, in scalars; the file stays one chapter.
    pub anchors: Vec<ChapterAnchor>,
    /// Plain-text footnote bodies linked from this chapter, as the iPhone reader lists them.
    pub footnotes: Vec<ReaderFootnote>,
    /// Hrefs of this chapter's links that lead to a note, not a plain cross-reference.
    #[serde(skip_serializing_if = "Vec::is_empty")]
    pub note_links: Vec<String>,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ReaderFootnote {
    pub number: Option<String>,
    pub text: String,
}

#[derive(Debug, Clone, PartialEq, Eq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ChapterAnchor {
    pub id: String,
    pub offset: usize,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct ChapterRequest {
    pub version: u32,
    pub html: Option<String>,
    #[serde(default)]
    pub text: String,
    pub css: Option<String>,
    #[serde(default)]
    pub preferences: ReaderPreferences,
    #[serde(default)]
    pub search_text: String,
    #[serde(default)]
    pub audio_text: String,
    /// `[start, end)` in scalars of `audio_text`: the sentence being heard inside it.
    #[serde(default)]
    pub audio_sentence: Option<[usize; 2]>,
    /// `[start, end)` in UTF-16 units of the chapter text: the reader's own highlights, painted as marks.
    #[serde(default)]
    pub highlights: Vec<[usize; 2]>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase", default)]
pub struct ReaderPreferences {
    pub font_scale: f64,
    pub line_height: f64,
    pub width_rem: f64,
}

impl Default for ReaderPreferences {
    fn default() -> Self {
        Self {
            font_scale: 1.05,
            line_height: 1.75,
            width_rem: 48.0,
        }
    }
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ReaderChapter {
    pub version: u32,
    pub offset_unit: &'static str,
    pub text: String,
    pub css: String,
    pub pages: Vec<ReaderPage>,
    pub search_matches: Vec<ReaderMatch>,
    pub audio_match: Option<ReaderMatch>,
    pub anchors: Vec<ReaderAnchor>,
}

#[derive(Debug, Serialize)]
pub struct ReaderPage {
    pub html: String,
    pub start: usize,
    pub end: usize,
}

#[derive(Debug, Clone, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ReaderMatch {
    pub start: usize,
    pub end: usize,
    pub page_index: usize,
}

#[derive(Debug, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct ReaderAnchor {
    pub id: String,
    pub page_index: usize,
}
