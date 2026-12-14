//! Text-layer PDF ingestion. OCR is a separate, explicit capability.
//!
//! - `content_repair`: content-stream fixes and drawn/text operator checks.
//! - `page_text`: page text cleanup, running lines and paragraph reflow (reading order).
//! - `headings`: chapter-marker heuristics and fixed-size sections without an outline.
mod content_repair;
mod headings;
mod page_text;

use super::IngestionError;
use crate::epub::{Book, Chapter};
use crate::toc::TocItem;
use content_repair::{
    expand_quote_operators, has_drawn_content, page_shows_text, repair_cmap_names,
};
pub(crate) use headings::FRONT_MATTER;
use headings::{heading_starts, section_starts, split_oversized, MIN_PAGES_FOR_SECTIONS};
use page_text::{join_pages, normalize_page, reflow_paragraphs, strip_running_lines};
use pdf_extract::{decode_text_string, Document, PlainTextOutput};
use std::path::Path;
use std::sync::atomic::{AtomicUsize, Ordering};
use std::sync::Mutex;

/// Page extraction is CPU bound; more threads than this cost memory on phones for little time.
const MAX_EXTRACTION_THREADS: usize = 4;
/// Pages extracted between two cancellation checks.
const EXTRACTION_BATCH: usize = 32;

/// A page needs this many non-space characters to count as having a text layer.
const MIN_READABLE_CHARS: usize = 20;
/// Books shorter than this are never judged as scans (a cover plus a few short pages).
const MIN_PAGES_FOR_SCAN_CHECK: usize = 5;

pub(crate) const MAX_SOURCE_BYTES: usize = 256 * 1024 * 1024;

/// Client-side OCR for pages with no text layer (Apple Vision, ML Kit, Windows.Media.Ocr,
/// an installed Tesseract). The core never links an OCR engine: it asks the client for the
/// text of a page by its 1-based number. `None` or empty text leaves the page skipped.
pub trait PageOcr {
    fn recognize(&self, page_number: u32) -> Option<String>;
}

/// Records the pages the ingestion would hand to OCR, recognising nothing.
struct RecordPages(std::cell::RefCell<Vec<u32>>);
impl PageOcr for RecordPages {
    fn recognize(&self, page_number: u32) -> Option<String> {
        self.0.borrow_mut().push(page_number);
        None
    }
}

/// `work` applied to every item, with the results in the order of the items.
/// Uses a few threads where the platform has them.
fn map_in_order<T: Sync, R: Send>(items: &[T], work: impl Fn(&T) -> R + Sync) -> Vec<R> {
    let workers = if cfg!(target_arch = "wasm32") {
        1
    } else {
        std::thread::available_parallelism()
            .map_or(1, usize::from)
            .min(MAX_EXTRACTION_THREADS)
            .min(items.len())
    };
    if workers < 2 {
        return items.iter().map(work).collect();
    }
    let next = AtomicUsize::new(0);
    let done = Mutex::new(Vec::with_capacity(items.len()));
    std::thread::scope(|scope| {
        for _ in 0..workers {
            scope.spawn(|| loop {
                let index = next.fetch_add(1, Ordering::Relaxed);
                let Some(item) = items.get(index) else {
                    break;
                };
                let result = work(item);
                done.lock()
                    .unwrap_or_else(std::sync::PoisonError::into_inner)
                    .push((index, result));
            });
        }
    });
    let mut done = done
        .into_inner()
        .unwrap_or_else(std::sync::PoisonError::into_inner);
    done.sort_unstable_by_key(|(index, _)| *index);
    done.into_iter().map(|(_, result)| result).collect()
}

pub struct PdfTextIngestion;
impl PdfTextIngestion {
    /// The 1-based numbers of the pages that draw content but have no text layer: the pages a
    /// client OCR would have to read. A scan with no text at all still lists its pages.
    pub fn image_pages(path: &Path, source: &[u8]) -> Result<Vec<u32>, IngestionError> {
        let recorder = RecordPages(Default::default());
        match Self::from_bytes_with_ocr(path, source, &|| false, Some(&recorder)) {
            Ok(_) => {}
            // "No page has selectable text" is the very case this lists the pages for.
            Err(IngestionError::InvalidInput { message })
                if message.contains("OCR is required") => {}
            Err(error) => return Err(error),
        }
        Ok(recorder.0.into_inner())
    }

    pub fn from_bytes(path: &Path, source: &[u8]) -> Result<Book, IngestionError> {
        Self::from_bytes_with_cancel(path, source, &|| false)
    }

    pub fn from_bytes_with_cancel(
        path: &Path,
        source: &[u8],
        cancelled: &dyn Fn() -> bool,
    ) -> Result<Book, IngestionError> {
        Self::from_bytes_with_ocr(path, source, cancelled, None)
    }

    /// Like [`Self::from_bytes_with_cancel`], asking `ocr` for the text of pages that have
    /// none. Without OCR such a page is skipped and counted in `Book::skipped_pages`.
    pub fn from_bytes_with_ocr(
        path: &Path,
        source: &[u8],
        cancelled: &dyn Fn() -> bool,
        ocr: Option<&dyn PageOcr>,
    ) -> Result<Book, IngestionError> {
        // The dependency has fallible-input paths implemented with panics. Do not
        // let malformed content unwind across the embedded C ABI boundary.
        std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
            Self::extract(path, source, cancelled, ocr)
        }))
        .map_err(|_| extraction_error("malformed or unsupported PDF content"))?
    }

    fn extract(
        path: &Path,
        source: &[u8],
        cancelled: &dyn Fn() -> bool,
        ocr: Option<&dyn PageOcr>,
    ) -> Result<Book, IngestionError> {
        if cancelled() {
            return Err(IngestionError::Cancelled);
        }
        if source.len() > MAX_SOURCE_BYTES {
            return Err(invalid("PDF exceeds the 256 MiB input limit"));
        }
        let mut doc = Document::load_mem(source).map_err(extraction_error)?;
        if doc.is_encrypted() {
            doc.decrypt("")
                .map_err(|_| invalid("This PDF requires a password before its text can be read"))?;
        }
        repair_cmap_names(&mut doc);
        expand_quote_operators(&mut doc);
        let pages = doc.get_pages();
        if pages.is_empty() || pages.len() > 20_000 {
            return Err(invalid(
                "PDF page count is empty or exceeds the 20000-page limit",
            ));
        }
        let labels = super::pdf_page_labels::labels(&doc, pages.len())?;
        let mut text = Vec::new();
        let mut total = 0usize;
        let mut skipped_pages = 0usize;
        let mut drawn_without_text = false;
        let mut readable_pages = 0usize;
        let numbered: Vec<_> = pages.iter().collect();
        for batch in numbered.chunks(EXTRACTION_BATCH) {
            if cancelled() {
                return Err(IngestionError::Cancelled);
            }
            let extracted = map_in_order(batch, |(number, _)| {
                let mut page = String::new();
                // One page the extractor cannot read (an image or form-only page, damaged
                // content) is skipped and counted; it never rejects the rest of the book.
                let result = std::panic::catch_unwind(std::panic::AssertUnwindSafe(|| {
                    pdf_extract::output_doc_page(
                        &doc,
                        &mut PlainTextOutput::new(&mut page),
                        **number,
                    )
                }));
                (page, matches!(result, Ok(Ok(_))))
            });
            for (&(number, page_id), (mut page, readable)) in batch.iter().zip(extracted) {
                let unreadable = !readable;
                if unreadable {
                    // A page that shows text but cannot be extracted is damage, not an image.
                    if page_shows_text(&doc, *page_id) {
                        return Err(extraction_error("malformed or unsupported PDF content"));
                    }
                    page.clear();
                }
                page = normalize_page(page.trim());
                if page.trim().is_empty() {
                    let drawn = unreadable || has_drawn_content(&doc, *page_id).unwrap_or(true);
                    if drawn {
                        if let Some(recognized) = ocr
                            .and_then(|ocr| ocr.recognize(*number))
                            .map(|text| normalize_page(text.trim()))
                            .filter(|text| !text.is_empty())
                        {
                            page = recognized;
                        }
                    }
                    if page.trim().is_empty() {
                        // Covers, figures and blank pages have nothing to narrate: skip and count.
                        skipped_pages += 1;
                        drawn_without_text |= drawn;
                    }
                }
                if page.chars().filter(|c| !c.is_whitespace()).count() >= MIN_READABLE_CHARS {
                    readable_pages += 1;
                } else if !page.trim().is_empty() {
                    // A stray mark on a scanned page is not a text layer.
                    drawn_without_text |= has_drawn_content(&doc, *page_id).unwrap_or(true);
                }
                total = total.saturating_add(page.len());
                if total > 32 * 1024 * 1024 {
                    return Err(invalid("PDF extracted text exceeds the 32 MiB limit"));
                }
                text.push(page);
            }
        }
        // A scan with an OCR artefact or two per page has pages, but nothing to narrate.
        let nearly_textless = text.len() >= MIN_PAGES_FOR_SCAN_CHECK
            && readable_pages.saturating_mul(20) < text.len();
        if skipped_pages == text.len() || nearly_textless {
            if drawn_without_text {
                return Err(invalid(
                    "No PDF page has selectable text; OCR is required before narration",
                ));
            }
            return Err(IngestionError::NoReadableText);
        }
        if cancelled() {
            return Err(IngestionError::Cancelled);
        }
        strip_running_lines(&mut text);
        let (mut toc, starts) = super::pdf_outline::structure(&doc, &pages)?;
        let mut chapters = Vec::new();
        let starts = if starts.is_empty() {
            split_oversized(heading_starts(&text), &text)
        } else {
            starts
        };
        // One chapter per page is only a navigation anchor, not a contents list.
        let per_page = starts.is_empty() && text.len() <= MIN_PAGES_FOR_SECTIONS;
        let starts = if starts.is_empty() {
            section_starts(&text, &labels)
        } else {
            starts
        };
        if toc.is_empty() && starts.len() > 1 && !per_page {
            toc = starts
                .iter()
                .map(|(page, title, level)| TocItem {
                    title: title.clone(),
                    href: format!("page-{}", page + 1),
                    level: *level,
                    children: Vec::new(),
                })
                .collect();
        }
        for (position, (start, title, level)) in starts.iter().enumerate() {
            let end = starts.get(position + 1).map_or(text.len(), |next| next.0);
            let content = join_pages(&text[*start..end]);
            let (content, paragraph_ends) = reflow_paragraphs(&content);
            chapters.push(Chapter {
                index: (position + 1).to_string(),
                name: title.clone(),
                source_path: format!("page-{}", start + 1),
                text: content,
                paragraph_ends,
                heading_ends: Vec::new(),
                language_spans: Vec::new(),
                level: *level,
                footnotes: Vec::new(),
                note_marks: Vec::new(),
                note_links: Vec::new(),
                anchors: Vec::new(),
            });
        }
        Ok(Book {
            title: info(&doc, b"Title")
                .filter(|s| !s.trim().is_empty())
                .unwrap_or_else(|| {
                    path.file_stem()
                        .unwrap_or_default()
                        .to_string_lossy()
                        .into_owned()
                }),
            author: info(&doc, b"Author").unwrap_or_default(),
            language: doc
                .catalog()
                .ok()
                .and_then(|cat| cat.get(b"Lang").ok())
                .and_then(|o| decode_text_string(o).ok()),
            chapters,
            toc,
            cover: None,
            cover_mime: None,
            skipped_documents: Vec::new(),
            skipped_pages,
        })
    }
}
fn info(doc: &Document, key: &[u8]) -> Option<String> {
    let value = doc.trailer.get(b"Info").ok()?;
    let dict = super::pdf_outline::dictionary(doc, value).ok()?;
    decode_text_string(dict.get(key).ok()?).ok()
}
pub(super) fn invalid(message: &str) -> IngestionError {
    IngestionError::InvalidInput {
        message: message.into(),
    }
}
fn extraction_error(error: impl std::fmt::Display) -> IngestionError {
    IngestionError::ExtractionFailed {
        message: format!("PDF text extraction failed: {error}"),
    }
}

#[cfg(test)]
mod tests {
    use super::{normalize_page, reflow_paragraphs};

    #[test]
    fn ligatures_map_to_letters() {
        assert_eq!(
            normalize_page("of\u{fb01}cial \u{fb02}uxo \u{fb00}\u{fb03}\u{fb04}\u{fb05}\u{fb06}"),
            "official fluxo ffffiffl".to_string() + "stst"
        );
    }

    #[test]
    fn a_dialogue_dash_opens_a_new_paragraph() {
        let (text, ends) = reflow_paragraphs(
            "Ele disse isto e foi embora\n\u{2014} Fala dela.\n\u{2014} Outra fala.",
        );
        assert_eq!(
            text,
            "Ele disse isto e foi embora\n\u{2014} Fala dela.\n\u{2014} Outra fala."
        );
        assert_eq!(ends, vec![27, 40, text.chars().count()]);
    }

    #[test]
    fn hyphen_before_uppercase_keeps_the_hyphen_and_the_blank_run_stays() {
        let (text, ends) = reflow_paragraphs("Rio-\nBranco segue\n\nFim");
        assert_eq!(text, "Rio- Branco segue\n\nFim");
        assert_eq!(ends, vec![17, 22]);
    }
}

#[cfg(test)]
mod parallel_tests {
    use std::sync::{mpsc, Mutex};
    use std::time::Duration;

    #[test]
    fn pages_are_worked_on_at_the_same_time_and_stay_in_order() {
        if std::thread::available_parallelism().map_or(1, usize::from) < 2 {
            return;
        }
        let (second_started, wait_for_second) = mpsc::channel();
        let wait_for_second = Mutex::new(wait_for_second);
        let pages: Vec<usize> = (0..32).collect();
        let results = super::map_in_order(&pages, |&page| {
            if page == 1 {
                let _ = second_started.send(());
            }
            let overlapped = page != 0
                || wait_for_second
                    .lock()
                    .unwrap()
                    .recv_timeout(Duration::from_secs(5))
                    .is_ok();
            (page, overlapped)
        });
        assert_eq!(
            results,
            pages.iter().map(|&page| (page, true)).collect::<Vec<_>>()
        );
    }
}
