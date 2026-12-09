//! Text-layer PDF ingestion. OCR is a separate, explicit capability.
use super::IngestionError;
use crate::epub::{Book, Chapter};
use crate::toc::TocItem;
use pdf_extract::{
    content::{Content, Operation},
    decode_text_string, Document, Object, PlainTextOutput,
};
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
// calibre writes `/CMapName Font-cmap def` without the slash on the value. The CMap lexer
// used by `pdf_extract` silently stops at that hyphen, so every glyph decodes to nothing.
// The name does not take part in decoding: drop the malformed line.
fn repair_cmap_names(doc: &mut Document) {
    // Fonts may be objects of their own or inline in a resource dictionary.
    let mut pending: Vec<&Object> = doc.objects.values().collect();
    let mut maps = Vec::new();
    while let Some(object) = pending.pop() {
        match object {
            Object::Dictionary(dictionary) => {
                if let Ok(id) = dictionary.get(b"ToUnicode").and_then(Object::as_reference) {
                    maps.push(id);
                }
                pending.extend(dictionary.iter().map(|(_, value)| value));
            }
            Object::Array(items) => pending.extend(items),
            _ => {}
        }
    }
    for id in maps {
        let Ok(stream) = doc
            .get_object_mut(id)
            .and_then(|object| object.as_stream_mut())
        else {
            continue;
        };
        let content = stream
            .decompressed_content()
            .unwrap_or_else(|_| stream.content.clone());
        let malformed = |line: &[u8]| {
            line.trim_ascii()
                .strip_prefix(b"/CMapName")
                .is_some_and(|value| !value.trim_ascii_start().starts_with(b"/"))
        };
        let is_break = |byte: &u8| matches!(byte, b'\r' | b'\n');
        if content.split(is_break).any(malformed) {
            let kept: Vec<&[u8]> = content
                .split(is_break)
                .filter(|line| !malformed(line))
                .collect();
            stream.set_plain_content(kept.join(&b'\n'));
        }
    }
}

// `pdf_extract` ignores `'` and `"`, silently dropping their text. Spell each one with the
// operators it stands for (ISO 32000-1, 9.4.3).
fn expand_quote_operators(doc: &mut Document) {
    let pages: Vec<_> = doc.get_pages().into_values().collect();
    for page in pages {
        let Ok(bytes) = doc.get_page_content(page) else {
            continue;
        };
        let Ok(mut content) = Content::decode(&bytes) else {
            continue;
        };
        if !content
            .operations
            .iter()
            .any(|operation| matches!(operation.operator.as_str(), "'" | "\""))
        {
            continue;
        }
        let mut operations = Vec::with_capacity(content.operations.len());
        for operation in content.operations {
            let mut operands = operation.operands.clone();
            match (operation.operator.as_str(), operands.len()) {
                ("'", 1) => {}
                ("\"", 3) => {
                    let text = operands.split_off(2);
                    let character = operands.split_off(1);
                    operations.push(Operation::new("Tw", operands));
                    operations.push(Operation::new("Tc", character));
                    operands = text;
                }
                _ => {
                    operations.push(operation);
                    continue;
                }
            }
            operations.push(Operation::new("T*", Vec::new()));
            operations.push(Operation::new("Tj", operands));
        }
        content.operations = operations;
        // A page that cannot be rewritten keeps its original content.
        if let Ok(encoded) = content.encode() {
            let _ = doc.change_page_content(page, encoded);
        }
    }
}

// Distinguishes a scanned book (OCR would help) from a PDF with only blank pages.
/// Whether the page content has a text-showing operator, or cannot be read to rule it out.
fn page_shows_text(doc: &Document, page: pdf_extract::ObjectId) -> bool {
    let Ok(bytes) = doc.get_page_content(page) else {
        return true;
    };
    let Ok(content) = pdf_extract::content::Content::decode(&bytes) else {
        return true;
    };
    content
        .operations
        .iter()
        .any(|operation| matches!(operation.operator.as_str(), "Tj" | "TJ" | "'" | "\""))
}

fn has_drawn_content(doc: &Document, page: pdf_extract::ObjectId) -> Result<bool, IngestionError> {
    let bytes = doc.get_page_content(page).map_err(extraction_error)?;
    let content = pdf_extract::content::Content::decode(&bytes).map_err(extraction_error)?;
    Ok(content
        .operations
        .iter()
        .any(|operation| matches!(operation.operator.as_str(), "Do" | "BI")))
}

/// Lines shorter than this share of the typical line width may end a paragraph.
const SHORT_LINE_RATIO: f64 = 0.7;

/// True for a line that is only a chapter marker: "Capítulo 3", "CHAPTER IV", "Parte 2" or a
/// lone uppercase Roman numeral.
fn is_heading_line(line: &str) -> bool {
    let line = line.trim();
    let numeral = |w: &str| {
        !w.is_empty()
            && (w.chars().all(|c| c.is_ascii_digit()) && w.len() <= 4
                || w.len() <= 8 && w.chars().all(|c| "IVXLCDMivxlcdm".contains(c)))
    };
    let mut words = line.split_whitespace();
    match (words.next(), words.next(), words.next()) {
        (Some(w), None, None) => w.len() <= 8 && w.chars().all(|c| "IVXLCDM".contains(c)),
        (Some(w), Some(n), None) => {
            let w = w.to_lowercase();
            matches!(
                w.as_str(),
                "capítulo" | "capitulo" | "chapter" | "parte" | "part" | "capítol" | "chapitre"
            ) && numeral(n)
        }
        _ => false,
    }
}

/// "Chapter 3 - Title" on one line. `number` is set for the digits-only chapter number that
/// lets a later "4 - Title" (the word left out) continue the sequence.
struct TitledMarker {
    worded: bool,
    number: Option<u32>,
}

fn titled_marker(line: &str) -> Option<TitledMarker> {
    let line = line.trim();
    if line.chars().count() > 80 {
        return None;
    }
    let (at, separator) = [" - ", " – ", " — ", ": "]
        .iter()
        .filter_map(|s| line.find(s).map(|at| (at, *s)))
        .min()?;
    let (prefix, title) = (line[..at].trim(), line[at + separator.len()..].trim());
    if !is_titleable(title) {
        return None;
    }
    let worded = prefix.split_whitespace().count() == 2 && is_heading_line(prefix);
    let number = prefix.split_whitespace().last()?.parse().ok();
    let bare = number.is_some() && prefix.split_whitespace().count() == 1;
    (worded || bare).then_some(TitledMarker { worded, number })
}

/// A title needs letters or digits: ornaments such as "✤✤✤", "* * *" or "———" never qualify.
fn is_titleable(line: &str) -> bool {
    line.chars().any(char::is_alphanumeric)
}

/// Without an outline, a page whose first line is a chapter marker starts a chapter. Needs at
/// least two such pages, and a page packed with markers (a table of contents) never counts.
/// Falls back to one chapter per page, which stays the navigation anchor.
fn heading_starts(pages: &[String]) -> Vec<(usize, String, u32)> {
    let is_marker =
        |line: &str| is_heading_line(line) || titled_marker(line).is_some_and(|m| m.worded);
    let heading = |page: &String, previous: Option<u32>| -> Option<(String, Option<u32>)> {
        let mut lines = page.lines().map(str::trim).filter(|l| !l.is_empty());
        let first = lines.next()?;
        let markers = page.lines().filter(|l| is_marker(l)).count();
        if markers >= 3 {
            return None;
        }
        if let Some(titled) = titled_marker(first) {
            let continues = previous.is_some() && titled.number == previous.map(|n| n + 1);
            return (titled.worded || continues).then(|| (first.to_string(), titled.number));
        }
        if !is_heading_line(first) {
            return None;
        }
        // The real chapter name is the short line right after the marker, if any.
        let name = lines.next().filter(|l| {
            is_titleable(l)
                && !is_marker(l)
                && l.chars().count() <= 60
                && !l.ends_with(['.', ',', ';', ':'])
        });
        let title = match name {
            Some(name) => format!("{first} — {name}"),
            None => first.to_string(),
        };
        Some((title, None))
    };
    let mut previous = None;
    let mut found: Vec<(usize, String)> = Vec::new();
    for (i, page) in pages.iter().enumerate() {
        if let Some((title, number)) = heading(page, previous) {
            previous = number;
            found.push((i, title));
        }
    }
    if found.len() < 2 {
        return Vec::new();
    }
    let mut starts = Vec::new();
    if found[0].0 > 0 {
        starts.push((0, FRONT_MATTER.to_string(), 1));
    }
    starts.extend(found.into_iter().map(|(i, h)| (i, h, 1)));
    starts
}

/// The pages before the first detected chapter, until the book language is known.
pub(crate) const FRONT_MATTER: &str = "Front matter";

const MAX_HEURISTIC_CHARS: usize = 300_000;

/// A heuristic chapter far longer than a book chapter is cut at page boundaries.
fn split_oversized(
    starts: Vec<(usize, String, u32)>,
    pages: &[String],
) -> Vec<(usize, String, u32)> {
    let mut out = Vec::new();
    for (i, (start, title, level)) in starts.iter().enumerate() {
        let end = starts.get(i + 1).map_or(pages.len(), |next| next.0);
        let (mut part, mut size) = (1, 0);
        out.push((*start, title.clone(), *level));
        for page in *start..end {
            let len = pages[page].chars().count();
            if size > 0 && size + len > MAX_HEURISTIC_CHARS {
                part += 1;
                out.push((page, format!("{title} ({part})"), *level));
                size = 0;
            }
            size += len;
        }
    }
    out
}

const SECTION_PAGES: usize = 10;
/// Short documents keep one chapter per page, which stays the navigation anchor.
const MIN_PAGES_FOR_SECTIONS: usize = 12;

/// No outline and no chapter markers: fixed-size sections titled from their first text line.
fn section_starts(pages: &[String], labels: &[String]) -> Vec<(usize, String, u32)> {
    let per_page = |i: usize| (i, format!("Page {}", labels[i]), 1);
    if pages.len() <= MIN_PAGES_FOR_SECTIONS {
        return (0..pages.len()).map(per_page).collect();
    }
    (0..pages.len())
        .step_by(SECTION_PAGES)
        .map(|start| {
            let end = (start + SECTION_PAGES).min(pages.len());
            let title = pages[start..end]
                .iter()
                .flat_map(|p| p.lines())
                .map(str::trim)
                .find(|l| is_titleable(l))
                .map(|l| l.chars().take(60).collect::<String>());
            match title {
                Some(title) => (start, title, 1),
                None => per_page(start),
            }
        })
        .collect()
}

/// Maps typographic ligatures to letters, drops NULs and collapses runs of blanks (newlines stay).
fn normalize_page(page: &str) -> String {
    let mut out = String::with_capacity(page.len());
    let mut blank = false;
    for ch in page.chars() {
        let mapped = match ch {
            '\0' => continue,
            '\u{fb00}' => "ff",
            '\u{fb01}' => "fi",
            '\u{fb02}' => "fl",
            '\u{fb03}' => "ffi",
            '\u{fb04}' => "ffl",
            '\u{fb05}' | '\u{fb06}' => "st",
            ' ' | '\t' | '\u{a0}' => {
                if !blank {
                    out.push(' ');
                }
                blank = true;
                continue;
            }
            other => {
                blank = false;
                out.push(other);
                continue;
            }
        };
        blank = false;
        out.push_str(mapped);
    }
    out
}

/// Running headers, footers and page numbers repeat on many pages. The first and last line of
/// a page are dropped when the same line (digits aside) leads or ends at least three pages.
/// A layout-tool file slug ("Cap 00_Book.indd 2 04/07/2011"): never narration, anywhere on a page.
fn is_layout_slug(line: &str) -> bool {
    let line = line.to_ascii_lowercase();
    line.contains(".indd") || line.contains(".qxd")
}

fn strip_running_lines(pages: &mut [String]) {
    for page in pages.iter_mut() {
        if page.lines().any(is_layout_slug) {
            *page = page
                .lines()
                .filter(|l| !is_layout_slug(l))
                .collect::<Vec<_>>()
                .join("\n");
        }
    }
    if pages.len() < 3 {
        return;
    }
    let key = |line: &str| -> Option<String> {
        let line = line.trim();
        (!line.is_empty() && line.chars().count() <= 80).then(|| {
            line.chars()
                .map(|c| if c.is_ascii_digit() { '#' } else { c })
                .collect()
        })
    };
    let edges = |page: &str| -> Vec<String> {
        let lines: Vec<&str> = page.lines().filter(|l| !l.trim().is_empty()).collect();
        let mut keys = Vec::new();
        for line in [lines.first(), lines.last()].into_iter().flatten() {
            if lines.len() > 1 {
                keys.extend(key(line));
            }
        }
        keys.dedup();
        keys
    };
    let mut counts = std::collections::HashMap::<String, usize>::new();
    for page in pages.iter() {
        for k in edges(page) {
            *counts.entry(k).or_default() += 1;
        }
    }
    let repeated = |k: &str| counts.get(k).is_some_and(|n| *n >= 3);
    for page in pages.iter_mut() {
        let lines: Vec<&str> = page.lines().collect();
        let first = lines.iter().position(|l| !l.trim().is_empty());
        let last = lines.iter().rposition(|l| !l.trim().is_empty());
        if first == last {
            continue;
        }
        let kept: Vec<&str> = lines
            .iter()
            .enumerate()
            .filter(|(i, l)| {
                !((Some(*i) == first || Some(*i) == last) && key(l).is_some_and(|k| repeated(&k)))
            })
            .map(|(_, l)| *l)
            .collect();
        *page = kept.join("\n").trim().to_string();
    }
}

/// A page break is a paragraph break unless it visibly cuts a sentence: the page stops on a
/// letter, comma or hyphen and the next one opens in lowercase. Such a cut is a soft wrap.
fn join_pages(pages: &[String]) -> String {
    let mut out = String::new();
    for (i, page) in pages.iter().enumerate() {
        if i > 0 {
            let cut = out.ends_with(|c: char| c.is_alphabetic() || c == ',' || c == '-')
                && page.starts_with(char::is_lowercase);
            out.push_str(if cut { "\n" } else { "\n\n" });
        }
        out.push_str(page);
    }
    out
}

/// `pdf_extract` emits one `\n` per visual line. A lone `\n` is a soft wrap (joined with a
/// space, or glued back when a hyphenated word is split) unless it is a real paragraph end:
/// the next line opens with a dialogue dash, or the line is well short of the page width and
/// ends a sentence. Runs of two or more `\n` stay paragraph breaks. Returns the reflowed text
/// and its paragraph ends (in chars), consistent with that text.
fn reflow_paragraphs(text: &str) -> (String, Vec<usize>) {
    let lines: Vec<&str> = text.split('\n').collect();
    let mut widths: Vec<usize> = lines
        .iter()
        .map(|line| line.trim().chars().count())
        .filter(|width| *width > 0)
        .collect();
    widths.sort_unstable();
    let typical = widths
        .get(widths.len().saturating_mul(3) / 4)
        .copied()
        .unwrap_or(0) as f64;
    let mut out = String::new();
    let mut ends = Vec::new();
    let mut count = 0usize;
    let push = |out: &mut String, count: &mut usize, piece: &str| {
        out.push_str(piece);
        *count += piece.chars().count();
    };
    for (i, line) in lines.iter().enumerate() {
        let line = line.trim_end_matches('\r');
        push(&mut out, &mut count, line);
        let Some(next) = lines.get(i + 1) else {
            break;
        };
        let current = line.trim_end();
        let next_start = next.trim_start();
        if line.trim().is_empty() || next_start.is_empty() {
            // Part of a blank-line run: keep the separators verbatim.
            if !line.trim().is_empty() && ends.last() != Some(&count) {
                ends.push(count);
            }
            push(&mut out, &mut count, "\n");
            continue;
        }
        let hyphenated = current.ends_with('-')
            && current
                .chars()
                .rev()
                .nth(1)
                .is_some_and(char::is_alphabetic)
            && next_start.chars().next().is_some_and(char::is_lowercase);
        let dialogue = next_start.starts_with('\u{2014}');
        let short_sentence_end = (current.chars().count() as f64) < typical * SHORT_LINE_RATIO
            && current.ends_with(['.', '!', '?', ':', '\u{2026}']);
        if dialogue || short_sentence_end {
            ends.push(count);
            push(&mut out, &mut count, "\n");
        } else if hyphenated {
            out.truncate(out.trim_end().len() - 1);
            count = out.chars().count();
        } else {
            out.truncate(out.trim_end().len());
            count = out.chars().count();
            push(&mut out, &mut count, " ");
            // The soft wrap carried no paragraph end; the trailing space keeps words apart.
        }
    }
    // A blank-line run ends the paragraph before it, handled above; close the final one.
    let total = out.chars().count();
    if ends.last() != Some(&total) {
        ends.push(total);
    }
    (out, ends)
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
