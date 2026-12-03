//! Source dispatch shared by metadata inspection and actual conversion.
use crate::{
    epub::{self, Book},
    ingestion::{
        pdf_text::{PageOcr, PdfTextIngestion},
        IngestionError,
    },
    ocr_pages::OcrPages,
};
use std::path::Path;

#[derive(Debug, thiserror::Error)]
pub enum BookInputError {
    #[error(transparent)]
    Io(#[from] std::io::Error),
    #[error(transparent)]
    Epub(#[from] epub::EpubError),
    #[error(transparent)]
    Pdf(#[from] IngestionError),
}

/// The text a client OCR stored beside the book, if any.
fn recognised_pages(path: &Path) -> Result<Option<OcrPages>, BookInputError> {
    let pages = OcrPages::load(path).map_err(|error| {
        BookInputError::Io(std::io::Error::other(format!("OCR sidecar: {error}")))
    })?;
    Ok((!pages.pages.is_empty()).then_some(pages))
}

pub fn parse_book_source_with_cancel(
    path: &Path,
    source: &[u8],
    cancelled: &dyn Fn() -> bool,
) -> Result<Book, BookInputError> {
    parse_source_with_layout(path, source, false, cancelled)
}

#[cfg(test)]
thread_local! {
    static SOURCE_PARSES: std::cell::Cell<usize> = const { std::cell::Cell::new(0) };
}

/// Books parsed on the calling thread, for tests that bound parses per request.
#[cfg(test)]
pub(crate) fn source_parses_on_this_thread() -> usize {
    SOURCE_PARSES.with(std::cell::Cell::get)
}

fn count_source_parse() {
    #[cfg(test)]
    SOURCE_PARSES.with(|parses| parses.set(parses.get() + 1));
}

/// `chapter_per_file` keeps one chapter per EPUB file; PDFs are unaffected.
pub(crate) fn parse_source_with_layout(
    path: &Path,
    source: &[u8],
    chapter_per_file: bool,
    cancelled: &dyn Fn() -> bool,
) -> Result<Book, BookInputError> {
    count_source_parse();
    let mut book = if path
        .extension()
        .is_some_and(|ext| ext.eq_ignore_ascii_case("pdf"))
    {
        let ocr = recognised_pages(path)?;
        PdfTextIngestion::from_bytes_with_ocr(
            path,
            source,
            cancelled,
            ocr.as_ref().map(|pages| pages as &dyn PageOcr),
        )?
    } else {
        ensure_epub_within_limit(source.len() as u64)?;
        if chapter_per_file {
            epub::parse_epub_per_file(std::io::Cursor::new(source))?
        } else {
            epub::parse_epub(std::io::Cursor::new(source))?
        }
    };
    resolve_language(&mut book, cancelled);
    if is_pdf(path) {
        localize_front_matter(&mut book);
    }
    Ok(book)
}

/// Normalises the declared language to BCP 47 and, when the source declares none,
/// uses the language its own text confirms. Without that evidence it stays unset.
fn resolve_language(book: &mut Book, cancelled: &dyn Fn() -> bool) {
    book.language = book
        .language
        .take()
        .map(|tag| crate::language::normalize_tag(&tag))
        .filter(|tag| crate::language::valid_tag(tag) && !tag.eq_ignore_ascii_case("und"));
    if book.language.is_none() {
        // A cancelled detection leaves the language unset; the caller sees the cancel.
        book.language = crate::language::analyze_book(
            book.chapters.iter().map(|chapter| chapter.text.as_str()),
            None,
            cancelled,
        )
        .ok()
        .and_then(|analysis| analysis.confirmed);
    }
}

/// Names the synthetic pre-chapter section of a PDF in the book language. An outline
/// entry that the source itself titles keeps its words.
fn localize_front_matter(book: &mut Book) {
    use crate::ingestion::pdf_text::FRONT_MATTER;
    let primary = book
        .language
        .as_deref()
        .and_then(|tag| tag.split('-').next())
        .unwrap_or_default()
        .to_ascii_lowercase();
    let name = match primary.as_str() {
        "pt" => "Páginas iniciais",
        "es" => "Páginas preliminares",
        "fr" => "Pages liminaires",
        "it" => "Pagine iniziali",
        "de" => "Vorspann",
        _ => return,
    };
    fn titled(items: &[crate::toc::TocItem], path: &str) -> bool {
        items.iter().any(|item| {
            (item.href == path && item.title == FRONT_MATTER) || titled(&item.children, path)
        })
    }
    // Without an outline the contents list is built from the chapters, one entry each.
    let derived = book.toc.len() == book.chapters.len()
        && book.toc.iter().zip(&book.chapters).all(|(item, chapter)| {
            item.children.is_empty()
                && item.href == chapter.source_path
                && item.title == chapter.name
        });
    let Some(first) = book.chapters.first_mut() else {
        return;
    };
    if !derived && titled(&book.toc, &first.source_path) {
        return;
    }
    // A long section is cut into numbered parts, which keep their number.
    let Some(part) = first.name.strip_prefix(FRONT_MATTER) else {
        return;
    };
    first.name = format!("{name}{part}");
    if derived {
        book.toc[0].title.clone_from(&first.name);
    }
}

/// PDF front matter is retained, but must not be claimed as mapped source TOC.
pub fn verify_book_source(path: &Path, book: &Book) -> crate::structure::StructureVerification {
    use crate::structure::{StructureSource, StructureWarning};
    let mut result = crate::structure::verify_epub_toc(book);
    if !path
        .extension()
        .is_some_and(|ext| ext.eq_ignore_ascii_case("pdf"))
        || book.toc.is_empty()
    {
        return result;
    }
    fn mapped(items: &[crate::toc::TocItem], path: &str) -> bool {
        items
            .iter()
            .any(|item| item.href == path || mapped(&item.children, path))
    }
    let first_mapped = book
        .chapters
        .iter()
        .position(|chapter| mapped(&book.toc, &chapter.source_path));
    for (position, chapter) in book.chapters.iter().enumerate() {
        if !chapter.text.trim().is_empty() && !mapped(&book.toc, &chapter.source_path) {
            // Pages before the first outline entry are front matter: reported, not a defect.
            if first_mapped.is_some_and(|first| position < first) {
                result.notes.push(StructureWarning {
                    code: "PDF_FRONT_MATTER_OUTSIDE_TOC",
                    message: format!(
                        "Front matter at {} precedes the PDF outline",
                        chapter.source_path
                    ),
                });
                continue;
            }
            result.warnings.push(StructureWarning {
                code: "PDF_CONTENT_OUTSIDE_TOC",
                message: format!(
                    "Readable source content at {} is outside the PDF outline",
                    chapter.source_path
                ),
            });
            result.verified = false;
            result.source = StructureSource::SourceFallback;
        }
    }
    result
}

/// Metadata inspection preserves seekable EPUB reads instead of buffering assets.
pub fn parse_book_reader<R: std::io::Read + std::io::Seek>(
    path: &Path,
    reader: R,
) -> Result<Book, BookInputError> {
    parse_reader_with_layout(path, reader, false, &|| false)
}

/// Streams an EPUB from `reader`; a PDF is read into memory within its bound and the
/// bytes are dropped once its text is extracted.
pub(crate) fn parse_reader_with_layout<R: std::io::Read + std::io::Seek>(
    path: &Path,
    mut reader: R,
    chapter_per_file: bool,
    cancelled: &dyn Fn() -> bool,
) -> Result<Book, BookInputError> {
    count_source_parse();
    let mut book = if is_pdf(path) {
        let source = read_pdf_source(reader)?;
        let ocr = recognised_pages(path)?;
        PdfTextIngestion::from_bytes_with_ocr(
            path,
            &source,
            cancelled,
            ocr.as_ref().map(|pages| pages as &dyn PageOcr),
        )?
    } else {
        use std::io::SeekFrom;
        ensure_epub_within_limit(reader.seek(SeekFrom::End(0))?)?;
        reader.seek(SeekFrom::Start(0))?;
        if chapter_per_file {
            epub::parse_epub_per_file(reader)?
        } else {
            epub::parse_epub(reader)?
        }
    };
    resolve_language(&mut book, cancelled);
    if is_pdf(path) {
        localize_front_matter(&mut book);
    }
    Ok(book)
}

/// The whole source in memory, bounded like every book input.
pub fn read_book_source(path: &Path) -> Result<Vec<u8>, BookInputError> {
    if is_pdf(path) {
        read_pdf_source(std::fs::File::open(path)?)
    } else {
        use std::io::Read;
        let file = std::fs::File::open(path)?;
        ensure_epub_within_limit(file.metadata()?.len())?;
        let mut source = Vec::new();
        file.take(MAX_EPUB_SOURCE_BYTES + 1)
            .read_to_end(&mut source)?;
        ensure_epub_within_limit(source.len() as u64)?;
        Ok(source)
    }
}

/// EPUB sources share the PDF input bound.
const MAX_EPUB_SOURCE_BYTES: u64 = crate::ingestion::pdf_text::MAX_SOURCE_BYTES as u64;

/// Refuses an EPUB larger than the input bound before any of it is read.
fn ensure_epub_within_limit(size: u64) -> Result<(), BookInputError> {
    if size > MAX_EPUB_SOURCE_BYTES {
        return Err(BookInputError::Epub(epub::EpubError::SourceTooLarge {
            size,
            limit: MAX_EPUB_SOURCE_BYTES,
        }));
    }
    Ok(())
}

fn is_pdf(path: &Path) -> bool {
    path.extension()
        .is_some_and(|ext| ext.eq_ignore_ascii_case("pdf"))
}

pub(crate) fn read_pdf_source<R: std::io::Read + std::io::Seek>(
    mut reader: R,
) -> Result<Vec<u8>, BookInputError> {
    use std::io::{Read, SeekFrom};
    let limit = crate::ingestion::pdf_text::MAX_SOURCE_BYTES;
    let length = reader.seek(SeekFrom::End(0))?;
    let too_large = || {
        BookInputError::Pdf(IngestionError::InvalidInput {
            message: "PDF exceeds the 256 MiB input limit".into(),
        })
    };
    if length > limit as u64 {
        return Err(too_large());
    }
    reader.seek(SeekFrom::Start(0))?;
    let mut source = Vec::new();
    reader.take(limit as u64 + 1).read_to_end(&mut source)?;
    if source.len() > limit {
        return Err(too_large());
    }
    Ok(source)
}
