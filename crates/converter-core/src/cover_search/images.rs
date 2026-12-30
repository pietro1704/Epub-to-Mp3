//! Untrusted image bytes: type and size are checked before anything is decoded, and
//! every client receives the same bounded JPEG.
use super::{CoverCandidate, CoverSource};
use image::{ImageFormat, ImageReader};
use std::io::{Cursor, Read};
use std::path::Path;
use zip::ZipArchive;

pub(super) const MAX_IMAGE_BYTES: u64 = 15 * 1024 * 1024;
const MAX_PIXELS: u64 = 60_000_000;
const MIN_EDGE: u32 = 40;
const BOOK_PREFIX: &str = "book:";
const MAX_BOOK_COVERS: usize = 6;
const MAX_INSPECTED_ENTRIES: usize = 300;
/// Enough of an image to read its dimensions.
const HEADER_BYTES: u64 = 256 * 1024;

fn reader(bytes: &[u8]) -> Result<ImageReader<Cursor<&[u8]>>, String> {
    let reader = ImageReader::new(Cursor::new(bytes))
        .with_guessed_format()
        .map_err(|error| error.to_string())?;
    match reader.format() {
        Some(ImageFormat::Jpeg | ImageFormat::Png | ImageFormat::WebP | ImageFormat::Gif) => {
            Ok(reader)
        }
        _ => Err("unsupported image type".into()),
    }
}

fn dimensions(bytes: &[u8]) -> Result<(u32, u32), String> {
    reader(bytes)?
        .into_dimensions()
        .map_err(|error| error.to_string())
}

/// Validates `bytes` and returns a JPEG no larger than `max_edge` with its size.
pub(super) fn bounded_jpeg(bytes: &[u8], max_edge: u32) -> Result<(Vec<u8>, u32, u32), String> {
    if bytes.len() as u64 > MAX_IMAGE_BYTES {
        return Err("image is too large".into());
    }
    let (width, height) = dimensions(bytes)?;
    if width < MIN_EDGE || height < MIN_EDGE || u64::from(width) * u64::from(height) > MAX_PIXELS {
        return Err("image dimensions are out of bounds".into());
    }
    let mut picture = reader(bytes)?.decode().map_err(|error| error.to_string())?;
    if width.max(height) > max_edge {
        picture = picture.thumbnail(max_edge, max_edge);
    }
    let picture = picture.to_rgb8();
    let mut jpeg = Vec::new();
    image::codecs::jpeg::JpegEncoder::new_with_quality(&mut jpeg, 85)
        .encode_image(&picture)
        .map_err(|error| error.to_string())?;
    Ok((jpeg, picture.width(), picture.height()))
}

/// Reads at most `limit` bytes; a longer stream is an error.
pub(super) fn read_bounded(source: impl Read, limit: u64) -> Result<Vec<u8>, String> {
    let mut bytes = Vec::new();
    source
        .take(limit + 1)
        .read_to_end(&mut bytes)
        .map_err(|error| error.to_string())?;
    if bytes.len() as u64 > limit {
        return Err("file is too large".into());
    }
    Ok(bytes)
}

pub(super) fn file_bytes(path: &Path) -> Result<Vec<u8>, String> {
    let file = std::fs::File::open(path).map_err(|error| error.to_string())?;
    read_bounded(file, MAX_IMAGE_BYTES)
}

fn open_book(path: &Path) -> Option<ZipArchive<std::io::BufReader<std::fs::File>>> {
    let file = std::fs::File::open(path).ok()?;
    ZipArchive::new(std::io::BufReader::new(file)).ok()
}

/// The bytes of a `book:<entry>` reference.
pub(super) fn book_image_bytes(book: &Path, reference: &str) -> Result<Vec<u8>, String> {
    let name = reference
        .strip_prefix(BOOK_PREFIX)
        .ok_or("not a book image")?;
    let mut archive = open_book(book).ok_or("the book has no images")?;
    let index = crate::zip_names::member_index(&archive, name)
        .map_err(|error| error.to_string())?
        .ok_or("the book has no such image")?;
    let entry = archive.by_index(index).map_err(|error| error.to_string())?;
    read_bounded(entry, MAX_IMAGE_BYTES)
}

/// Cover-like pictures inside a zip book: files named as covers first, then the largest
/// portrait pictures. Other formats have none.
pub(super) fn book_candidates(book: &Path) -> Vec<CoverCandidate> {
    let Some(mut archive) = open_book(book) else {
        return Vec::new();
    };
    let mut found: Vec<(bool, u64, String)> = Vec::new();
    let mut inspected = 0;
    for index in 0..archive.len() {
        let Ok(entry) = archive.by_index(index) else {
            continue;
        };
        let Ok(name) = entry.name().map(std::borrow::Cow::into_owned) else {
            continue;
        };
        let lower = name.to_ascii_lowercase();
        let is_image = [".jpg", ".jpeg", ".png", ".webp", ".gif"]
            .iter()
            .any(|extension| lower.ends_with(extension));
        if !is_image || entry.size() > MAX_IMAGE_BYTES {
            continue;
        }
        inspected += 1;
        if inspected > MAX_INSPECTED_ENTRIES {
            break;
        }
        let mut header = Vec::new();
        if entry.take(HEADER_BYTES).read_to_end(&mut header).is_err() {
            continue;
        }
        let Ok((width, height)) = dimensions(&header) else {
            continue;
        };
        let file_name = lower.rsplit('/').next().unwrap_or(&lower);
        let named = ["cover", "capa", "front"]
            .iter()
            .any(|word| file_name.contains(word));
        let portrait = height > width && width >= 300 && height >= 400;
        if (named && width >= 150 && height >= 200) || portrait {
            found.push((named, u64::from(width) * u64::from(height), name));
        }
    }
    found.sort_by(|a, b| (b.0, b.1).cmp(&(a.0, a.1)));
    found
        .into_iter()
        .take(MAX_BOOK_COVERS)
        .map(|(_, _, name)| {
            let reference = format!("{BOOK_PREFIX}{name}");
            CoverCandidate {
                id: reference.clone(),
                source: CoverSource::Book,
                title: String::new(),
                author: String::new(),
                thumbnail: reference.clone(),
                image: reference,
            }
        })
        .collect()
}
