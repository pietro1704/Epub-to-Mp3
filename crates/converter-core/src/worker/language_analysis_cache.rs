//! The sampled language analysis of a book, stored beside its audio cache and read back for the
//! next request on the same source instead of sampling the whole book again.
use crate::{epub::Book, language::BookLanguageAnalysis};
use serde::{Deserialize, Serialize};
use std::path::Path;

/// Replaces the write-only `language-analysis-v1.json`, which had no reader and no identity.
const ANALYSIS_FILE: &str = "language-analysis-v2.json";
const LEGACY_ANALYSIS_FILE: &str = "language-analysis-v1.json";

#[derive(Serialize, Deserialize)]
struct StoredAnalysis {
    /// The source content hash the analysis was made from.
    identity: String,
    /// One chapter per EPUB file samples different chapter texts.
    chapter_per_file: bool,
    analysis: BookLanguageAnalysis,
}

/// The stored analysis of `book` when it was made from the same source, layout, declared
/// language and detector; otherwise a fresh one, stored for next time. `Err` means cancelled.
pub(super) fn load_or_analyze(
    cache_dir: &Path,
    identity: &str,
    chapter_per_file: bool,
    book: &Book,
    cancelled: &dyn Fn() -> bool,
) -> Result<BookLanguageAnalysis, ()> {
    let path = cache_dir.join(ANALYSIS_FILE);
    let declared = book.language.as_deref();
    if let Some(stored) = std::fs::read(&path)
        .ok()
        .and_then(|bytes| serde_json::from_slice::<StoredAnalysis>(&bytes).ok())
        .filter(|stored| {
            stored.identity == identity
                && stored.chapter_per_file == chapter_per_file
                && stored.analysis.declared.as_deref() == declared
                && stored.analysis.detector == crate::language::BOOK_ANALYSIS_DETECTOR
        })
    {
        return Ok(stored.analysis);
    }
    let analysis = crate::language::analyze_book(
        book.chapters.iter().map(|chapter| chapter.text.as_str()),
        declared,
        cancelled,
    )?;
    // The cache is an optimization: a failed write never fails the book.
    let _ = crate::cache::atomic_write_json(
        &path,
        &StoredAnalysis {
            identity: identity.to_owned(),
            chapter_per_file,
            analysis: analysis.clone(),
        },
    );
    let _ = std::fs::remove_file(cache_dir.join(LEGACY_ANALYSIS_FILE));
    Ok(analysis)
}
