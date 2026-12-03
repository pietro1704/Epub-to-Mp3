//! One parsed book per request. The session that lists a book and the worker that converts it
//! share this handle instead of reading, hashing and parsing the same file again.
use crate::{book_input::BookInputError, epub::Book};
use std::{
    fs::File,
    io,
    path::{Path, PathBuf},
    sync::OnceLock,
    time::SystemTime,
};

/// What the file system reports about the source when it was parsed. A different stamp means
/// the file was replaced, so its parsed book and hash no longer describe it.
#[derive(Debug, Clone, Copy, PartialEq, Eq)]
struct SourceStamp {
    size: u64,
    modified: Option<SystemTime>,
}

impl SourceStamp {
    fn of(metadata: &std::fs::Metadata) -> Self {
        Self {
            size: metadata.len(),
            modified: metadata.modified().ok(),
        }
    }

    fn read(path: &Path) -> io::Result<Self> {
        Ok(Self::of(&std::fs::metadata(path)?))
    }
}

/// A local EPUB/PDF with its parsed book and its lazily computed content hash. The raw bytes are
/// not kept: an EPUB is parsed from the file stream, a PDF's bytes are dropped after extraction.
#[derive(Debug)]
pub struct BookSource {
    path: PathBuf,
    chapter_per_file: bool,
    stamp: SourceStamp,
    book: Book,
    sha256: OnceLock<String>,
}

impl BookSource {
    /// Opens and parses `path`; `chapter_per_file` keeps one chapter per EPUB file.
    pub fn open(
        path: &Path,
        chapter_per_file: bool,
        cancelled: &dyn Fn() -> bool,
    ) -> Result<Self, BookInputError> {
        Self::parse(path, File::open(path)?, chapter_per_file, cancelled)
    }

    /// Parses an already opened `file` read from `path`.
    pub fn parse(
        path: &Path,
        file: File,
        chapter_per_file: bool,
        cancelled: &dyn Fn() -> bool,
    ) -> Result<Self, BookInputError> {
        let stamp = SourceStamp::of(&file.metadata()?);
        let book = crate::book_input::parse_reader_with_layout(
            path,
            io::BufReader::new(file),
            chapter_per_file,
            cancelled,
        )?;
        Ok(Self {
            path: path.to_path_buf(),
            chapter_per_file,
            stamp,
            book,
            sha256: OnceLock::new(),
        })
    }

    pub fn path(&self) -> &Path {
        &self.path
    }

    pub fn chapter_per_file(&self) -> bool {
        self.chapter_per_file
    }

    pub fn book(&self) -> &Book {
        &self.book
    }

    /// Whether the file still has the size and modification time it had when parsed.
    pub fn is_current(&self) -> bool {
        SourceStamp::read(&self.path).is_ok_and(|stamp| stamp == self.stamp)
    }

    /// Whether this parse can serve a request for `path` with the given chapter layout.
    pub fn serves(&self, path: &Path, chapter_per_file: bool) -> bool {
        self.path == path && self.chapter_per_file == chapter_per_file && self.is_current()
    }

    /// The SHA-256 of the source file, streamed once and kept. A file replaced since it was
    /// parsed fails instead of pairing the new bytes' hash with the old book.
    pub fn sha256(&self) -> io::Result<&str> {
        if let Some(hash) = self.sha256.get() {
            return Ok(hash);
        }
        let hash = crate::cache::sha256_file(&self.path)?;
        if !self.is_current() {
            return Err(io::Error::other(format!(
                "{} changed while it was being read",
                self.path.display()
            )));
        }
        Ok(self.sha256.get_or_init(|| hash))
    }
}
