//! The strict acceptance policy for a downloaded public EPUB, shared by every client: what the
//! file must look like before it may enter the library. Metadata and reading stay in `epub`.
use quick_xml::events::Event;
use quick_xml::name::ResolveResult;
use quick_xml::NsReader;
use std::io::{Read, Seek};
use zip::{CompressionMethod, ZipArchive};

const MIMETYPE: &str = "application/epub+zip";
const CONTAINER: &str = "META-INF/container.xml";
const CONTAINER_NAMESPACE: &[u8] = b"urn:oasis:names:tc:opendocument:xmlns:container";
const MAX_CONTAINER_BYTES: u64 = 64 * 1024;
const MAX_PACKAGE_BYTES: u64 = 2 * 1024 * 1024;
const MAX_CONTAINER_COMPRESSED_BYTES: u64 = 128 * 1024;

/// `Ok(())` when the archive is an acceptable EPUB, else the reason a client may show.
pub fn check_download_epub<R: Read + Seek>(reader: R) -> Result<(), String> {
    let mut archive = ZipArchive::new(reader)
        .map_err(|_| "Public book has an invalid EPUB archive".to_string())?;
    archive
        .validate_header_consistency()
        .map_err(|_| "Public book has an invalid EPUB archive".to_string())?;
    let mut mimetype = None;
    let mut container = None;
    for index in 0..archive.len() {
        let entry = archive
            .by_index_raw(index)
            .map_err(|_| "Public book has an invalid EPUB archive".to_string())?;
        let facts = (
            index,
            entry.header_start(),
            entry.compression(),
            entry.size(),
            entry.compressed_size(),
        );
        let name = entry
            .name()
            .map(|name| name.into_owned())
            .unwrap_or_default();
        match name.as_str() {
            "mimetype" => {
                if mimetype.replace(facts).is_some() {
                    return Err("EPUB has duplicate mimetype entries".into());
                }
            }
            CONTAINER => {
                if container.replace(facts).is_some() {
                    return Err("EPUB has duplicate containers".into());
                }
            }
            _ => {}
        }
    }
    let not_epub = || "Public book is not an EPUB".to_string();
    let (mime_index, mime_offset, mime_method, mime_size, mime_compressed) =
        mimetype.ok_or_else(not_epub)?;
    let (container_index, _, _, container_size, container_compressed) =
        container.ok_or_else(not_epub)?;
    if mime_offset != 0
        || mime_method != CompressionMethod::Stored
        || mime_size != MIMETYPE.len() as u64
        || mime_compressed != MIMETYPE.len() as u64
        || container_size == 0
        || container_size > MAX_CONTAINER_BYTES
        || container_compressed > MAX_CONTAINER_COMPRESSED_BYTES
        || read_entry(&mut archive, mime_index, MIMETYPE.len() as u64)? != MIMETYPE.as_bytes()
    {
        return Err(not_epub());
    }
    let container_xml = read_entry(&mut archive, container_index, MAX_CONTAINER_BYTES)?;
    let root_files = root_files(&container_xml)?;
    let package_present = (0..archive.len()).any(|index| {
        archive
            .by_index_raw(index)
            .map(|entry| {
                entry.size() > 0
                    && entry
                        .name()
                        .is_ok_and(|name| root_files.iter().any(|path| *path == *name))
            })
            .unwrap_or(false)
    });
    if !package_present {
        return Err("EPUB package is missing".into());
    }
    let packages: Vec<String> = root_files
        .iter()
        .filter_map(|path| read_text(&mut archive, path))
        .collect();
    if packages.iter().any(|package| copyrighted(package)) {
        return Err("Public book is under copyright".into());
    }
    if packages.iter().any(|package| from_wikisource(package)) && !has_text(&mut archive) {
        return Err("Public book has no text".into());
    }
    Ok(())
}

/// A package or content document, or nothing when it cannot be read whole.
fn read_text<R: Read + Seek>(archive: &mut ZipArchive<R>, name: &str) -> Option<String> {
    let mut text = String::new();
    let entry = archive.by_name(name).ok()?;
    entry
        .take(MAX_PACKAGE_BYTES)
        .read_to_string(&mut text)
        .ok()?;
    Some(text)
}

/// Project Gutenberg also hosts some copyrighted books and says so in `dc:rights`.
fn copyrighted(package: &str) -> bool {
    package
        .split("<dc:rights")
        .skip(1)
        .filter_map(|element| element.split_once('>'))
        .any(|(_, text)| text.trim_start().starts_with("Copyrighted"))
}

fn from_wikisource(package: &str) -> bool {
    package
        .split("<dc:source>https://")
        .skip(1)
        .filter_map(|source| source.split('/').next())
        .any(|host| host.ends_with(".wikisource.org"))
}

/// Whether a Wikisource export holds more than the pages its exporter adds to every book.
fn has_text<R: Read + Seek>(archive: &mut ZipArchive<R>) -> bool {
    let chapters: Vec<String> = archive
        .file_names()
        .filter_map(|name| Some(name.ok()?.into_owned()))
        .filter(|name| name.ends_with(".xhtml"))
        .filter(|name| {
            let file = name.rsplit('/').next().unwrap_or(name);
            !matches!(file, "nav.xhtml" | "title.xhtml" | "about.xhtml")
        })
        .collect();
    chapters.iter().any(|name| {
        // A chapter that cannot be judged is not proof of an empty book.
        let Some(chapter) = read_text(archive, name) else {
            return true;
        };
        let body = chapter.split_once("<body").map_or("", |(_, body)| body);
        body.contains("<img")
            || body
                .split('<')
                .filter_map(|tag| tag.split_once('>'))
                .any(|(_, text)| text.chars().any(char::is_alphanumeric))
    })
}

fn read_entry<R: Read + Seek>(
    archive: &mut ZipArchive<R>,
    index: usize,
    limit: u64,
) -> Result<Vec<u8>, String> {
    let invalid = || "Public book has an invalid EPUB archive".to_string();
    let mut entry = archive.by_index(index).map_err(|_| invalid())?;
    let mut bytes = Vec::new();
    entry
        .by_ref()
        .take(limit + 1)
        .read_to_end(&mut bytes)
        .map_err(|_| invalid())?;
    if bytes.len() as u64 > limit {
        return Err(invalid());
    }
    Ok(bytes)
}

fn root_files(xml: &[u8]) -> Result<Vec<String>, String> {
    let invalid = || "Public book has an invalid EPUB container".to_string();
    let text = std::str::from_utf8(xml).map_err(|_| invalid())?;
    let mut reader = NsReader::from_str(text);
    let (mut depth, mut saw_root) = (0usize, false);
    let mut files = Vec::new();
    loop {
        let (namespace, event) = reader.read_resolved_event().map_err(|_| invalid())?;
        let (start, opens) = match event {
            Event::Start(start) => (Some(start), true),
            Event::Empty(start) => (Some(start), false),
            Event::End(_) => {
                depth = depth.saturating_sub(1);
                (None, false)
            }
            Event::Eof => break,
            _ => (None, false),
        };
        if let Some(start) = start {
            let in_namespace =
                matches!(namespace, ResolveResult::Bound(ns) if ns.as_ref() == CONTAINER_NAMESPACE);
            let local = start.local_name();
            if !saw_root {
                if local.as_ref() != b"container" || !in_namespace {
                    return Err("EPUB container has an invalid root element".into());
                }
                saw_root = true;
            } else if in_namespace && local.as_ref() == b"rootfile" {
                let attr = |name: &[u8]| {
                    start
                        .attributes()
                        .flatten()
                        .find(|a| a.key.as_ref() == name)
                        .and_then(|a| a.unescape_value().ok().map(|v| v.into_owned()))
                };
                if attr(b"media-type").as_deref() == Some("application/oebps-package+xml") {
                    files.extend(attr(b"full-path"));
                }
            }
            if opens {
                depth += 1;
            }
        }
    }
    if !saw_root || depth != 0 {
        return Err(invalid());
    }
    Ok(files)
}

/// `{path}` in, `{"ok":true}` or `{"ok":false,"reason":..}` out.
pub fn check_download_epub_json(request_json: &str) -> Result<String, serde_json::Error> {
    #[derive(serde::Deserialize)]
    struct Request {
        path: String,
    }
    let request: Request = serde_json::from_str(request_json)?;
    let outcome = std::fs::File::open(&request.path)
        .map_err(|_| "Public book download is not readable".to_string())
        .and_then(|file| check_download_epub(std::io::BufReader::new(file)));
    serde_json::to_string(&match outcome {
        Ok(()) => serde_json::json!({"ok": true}),
        Err(reason) => serde_json::json!({"ok": false, "reason": reason}),
    })
}

#[cfg(test)]
mod tests {
    use super::*;
    use std::io::{Cursor, Write};
    use zip::write::SimpleFileOptions;
    use zip::ZipWriter;

    const CONTAINER_XML: &str = r#"<?xml version="1.0"?>
<container version="1.0" xmlns="urn:oasis:names:tc:opendocument:xmlns:container">
  <rootfiles><rootfile full-path="OEBPS/book.opf" media-type="application/oebps-package+xml"/></rootfiles>
</container>"#;

    struct Epub {
        mimetype_first: bool,
        mimetype: &'static str,
        mimetype_method: CompressionMethod,
        container: Option<String>,
        package: Option<&'static str>,
    }

    impl Default for Epub {
        fn default() -> Self {
            Self {
                mimetype_first: true,
                mimetype: MIMETYPE,
                mimetype_method: CompressionMethod::Stored,
                container: Some(CONTAINER_XML.into()),
                package: Some("<package/>"),
            }
        }
    }

    impl Epub {
        fn bytes(&self) -> Vec<u8> {
            let mut zip = ZipWriter::new(Cursor::new(Vec::new()));
            let stored = SimpleFileOptions::default().compression_method(CompressionMethod::Stored);
            let mime = SimpleFileOptions::default().compression_method(self.mimetype_method);
            if !self.mimetype_first {
                zip.start_file("filler.txt", stored).unwrap();
                zip.write_all(b"x").unwrap();
            }
            zip.start_file("mimetype", mime).unwrap();
            zip.write_all(self.mimetype.as_bytes()).unwrap();
            if let Some(container) = &self.container {
                zip.start_file(CONTAINER, stored).unwrap();
                zip.write_all(container.as_bytes()).unwrap();
            }
            if let Some(package) = self.package {
                zip.start_file("OEBPS/book.opf", stored).unwrap();
                zip.write_all(package.as_bytes()).unwrap();
            }
            zip.finish().unwrap().into_inner()
        }

        fn check(&self) -> Result<(), String> {
            check_download_epub(Cursor::new(self.bytes()))
        }
    }

    #[test]
    fn a_well_formed_epub_is_accepted() {
        assert_eq!(Epub::default().check(), Ok(()));
    }

    #[test]
    fn a_copyrighted_gutenberg_book_is_rejected() {
        let package = |rights| Epub {
            package: Some(rights),
            ..Epub::default()
        };
        assert_eq!(
            package(
                r#"<package><dc:rights id="r">Copyrighted. Read the notice.</dc:rights></package>"#
            )
            .check(),
            Err("Public book is under copyright".to_string())
        );
        assert_eq!(
            package("<package><dc:rights>Public domain in the USA.</dc:rights></package>").check(),
            Ok(())
        );
        // A Wikisource export names the free licences of its text.
        assert_eq!(
            package(
                r#"<package><dc:rights xml:lang="en">Creative Commons BY-SA 3.0</dc:rights><dc:rights xml:lang="en">GNU Free Documentation License</dc:rights></package>"#
            )
            .check(),
            Ok(())
        );
    }

    #[test]
    fn each_policy_check_rejects_with_its_reason() {
        let not_epub = Err("Public book is not an EPUB".to_string());
        assert_eq!(
            Epub {
                container: None,
                ..Epub::default()
            }
            .check(),
            not_epub
        );
        assert_eq!(
            Epub {
                mimetype_first: false,
                ..Epub::default()
            }
            .check(),
            not_epub
        );
        assert_eq!(
            Epub {
                mimetype: "application/zip+epub",
                ..Epub::default()
            }
            .check(),
            not_epub
        );
        assert_eq!(
            Epub {
                mimetype_method: CompressionMethod::Deflated,
                ..Epub::default()
            }
            .check(),
            not_epub
        );
        assert_eq!(
            Epub {
                package: None,
                ..Epub::default()
            }
            .check(),
            Err("EPUB package is missing".to_string())
        );
        assert_eq!(
            Epub {
                container: Some("<unclosed>".into()),
                ..Epub::default()
            }
            .check(),
            Err("EPUB container has an invalid root element".to_string())
        );
        assert_eq!(
            Epub {
                container: Some(format!("{}<container", CONTAINER_XML)),
                ..Epub::default()
            }
            .check(),
            Err("Public book has an invalid EPUB container".to_string())
        );
    }

    /// WIKISOURCE-EMPTY-EXPORT: the recorded export of `Dom Casmurro (1899)`, a page whose
    /// scan is gone: a title page, an empty chapter and the notes about Wikisource.
    #[test]
    fn a_wikisource_export_without_the_text_is_rejected() {
        let empty = include_bytes!("../tests/fixtures/wikisource/empty_export.fixture");
        assert_eq!(
            check_download_epub(Cursor::new(empty)),
            Err("Public book has no text".to_string())
        );
    }

    #[test]
    fn a_truncated_archive_is_invalid() {
        let bytes = Epub::default().bytes();
        assert_eq!(
            check_download_epub(Cursor::new(&bytes[..45])),
            Err("Public book has an invalid EPUB archive".to_string())
        );
    }

    #[test]
    fn json_reports_ok_or_reason() {
        let dir = std::env::temp_dir().join(format!("epub-check-{}", std::process::id()));
        std::fs::create_dir_all(&dir).unwrap();
        let path = dir.join("book.epub");
        std::fs::write(&path, Epub::default().bytes()).unwrap();
        let request = serde_json::json!({"path": path}).to_string();
        assert_eq!(
            check_download_epub_json(&request).unwrap(),
            r#"{"ok":true}"#
        );
        std::fs::write(&path, b"nope").unwrap();
        assert!(check_download_epub_json(&request)
            .unwrap()
            .contains(r#""ok":false"#));
        std::fs::remove_dir_all(dir).unwrap();
    }
}
