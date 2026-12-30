//! The cached copy of Gutenberg's `pg_catalog.csv.gz`.
use std::io::Read;
use std::path::Path;
use std::time::Duration;

use url::Url;

use super::Book;

const CATALOG_URL: &str = "https://www.gutenberg.org/cache/epub/feeds/pg_catalog.csv.gz";
const FILE: &str = "pg_catalog.csv.gz";
/// Gutenberg rebuilds the CSV weekly.
const MAX_AGE: Duration = Duration::from_secs(7 * 24 * 60 * 60);
const MAX_CSV_BYTES: u64 = 100 * 1024 * 1024;
const HEADER: &str = "Text#,Type,Issued,Title,Language,Authors,";

/// The catalog text: the cached copy while fresh, else a new download, else the old copy.
pub(super) fn load(
    directory: &Path,
    fetch: &dyn Fn(&Url) -> Result<Vec<u8>, String>,
) -> Result<String, String> {
    let file = directory.join(FILE);
    let age = std::fs::metadata(&file)
        .and_then(|metadata| metadata.modified())
        .ok()
        .map(|modified| modified.elapsed().unwrap_or_default());
    let cached = || {
        std::fs::read(&file)
            .map_err(|error| error.to_string())
            .and_then(|bytes| unpack(&bytes))
    };
    if age.is_some_and(|age| age < MAX_AGE) {
        if let Ok(csv) = cached() {
            return Ok(csv);
        }
    }
    let url = Url::parse(CATALOG_URL).map_err(|error| error.to_string())?;
    match fetch(&url).and_then(|bytes| Ok((unpack(&bytes)?, bytes))) {
        Ok((csv, bytes)) => {
            // A full disk must not fail a search that already has the catalog.
            let _ = store(directory, &file, &bytes);
            Ok(csv)
        }
        Err(error) => cached().map_err(|_| error),
    }
}

fn store(directory: &Path, file: &Path, bytes: &[u8]) -> std::io::Result<()> {
    std::fs::create_dir_all(directory)?;
    let mut partial = tempfile::NamedTempFile::new_in(directory)?;
    std::io::Write::write_all(&mut partial, bytes)?;
    partial.persist(file)?;
    Ok(())
}

fn unpack(bytes: &[u8]) -> Result<String, String> {
    let mut csv = String::new();
    flate2::read::GzDecoder::new(bytes)
        .take(MAX_CSV_BYTES + 1)
        .read_to_string(&mut csv)
        .map_err(|error| error.to_string())?;
    if csv.len() as u64 > MAX_CSV_BYTES || !csv.starts_with(HEADER) {
        return Err("not the Gutenberg catalog".into());
    }
    Ok(csv)
}

/// The text editions of the catalog that `wanted` accepts.
pub(super) fn books(csv: &str, wanted: &dyn Fn(&Book) -> bool) -> Vec<Book> {
    let mut rows = Rows(csv);
    rows.next();
    rows.filter_map(|row| book(&row))
        .filter(|book| wanted(book))
        .collect()
}

fn book(row: &[String]) -> Option<Book> {
    let [id, kind, _, title, language, authors, ..] = row else {
        return None;
    };
    let id: u32 = id.parse().ok().filter(|id| *id > 0)?;
    let title = title.split_whitespace().collect::<Vec<_>>().join(" ");
    if kind != "Text" || title.is_empty() {
        return None;
    }
    let languages = language
        .split(';')
        .map(|code| code.trim().to_owned())
        .filter(|code| !code.is_empty())
        .collect();
    Some(Book::gutenberg(
        id,
        title,
        names(authors),
        languages,
        format!("https://www.gutenberg.org/ebooks/{id}.epub3.images"),
    ))
}

/// `Twain, Mark, 1835-1910; Doe, Jane [Translator]` to the authors without dates.
fn names(authors: &str) -> Vec<String> {
    let all: Vec<&str> = authors
        .split(';')
        .map(str::trim)
        .filter(|name| !name.is_empty())
        .collect();
    let writers: Vec<&str> = all.iter().copied().filter(|n| !n.ends_with(']')).collect();
    if writers.is_empty() { all } else { writers }
        .into_iter()
        .map(|name| {
            name.split(", ")
                .filter(|part| !part.chars().any(|c| c.is_ascii_digit()))
                .collect::<Vec<_>>()
                .join(", ")
        })
        .filter(|name| !name.is_empty())
        .collect()
}

/// RFC 4180 rows: quoted fields may hold commas, quotes and line breaks.
struct Rows<'a>(&'a str);

impl Iterator for Rows<'_> {
    type Item = Vec<String>;

    fn next(&mut self) -> Option<Vec<String>> {
        if self.0.is_empty() {
            return None;
        }
        let mut row = Vec::new();
        let mut field = String::new();
        let mut quoted = false;
        let mut chars = self.0.char_indices().peekable();
        let mut end = self.0.len();
        while let Some((index, c)) = chars.next() {
            match c {
                '"' if quoted && chars.peek().is_some_and(|(_, next)| *next == '"') => {
                    chars.next();
                    field.push('"');
                }
                '"' => quoted = !quoted,
                ',' if !quoted => row.push(std::mem::take(&mut field)),
                '\n' if !quoted => {
                    end = index + 1;
                    break;
                }
                '\r' if !quoted => {}
                _ => field.push(c),
            }
        }
        self.0 = &self.0[end..];
        row.push(field);
        Some(row)
    }
}
