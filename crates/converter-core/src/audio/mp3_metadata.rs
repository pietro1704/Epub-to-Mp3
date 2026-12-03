//! Chapter metadata publication and bounded front-cover embedding.
use super::audio_validation::{invalid_audio, native_audio_info, validate_audio};
use super::cover_image_validation::validate_cover_container;
use super::AudioError;
use serde::{Deserialize, Serialize};
use std::fs::{self, File};
use std::io::{self, Read};
use std::path::Path;

#[derive(Debug, Clone, Serialize, Deserialize, PartialEq, Eq)]
#[serde(rename_all = "camelCase")]
pub struct ChapterMetadata {
    pub index: usize,
    #[serde(default)]
    pub source_index: usize,
    pub title: String,
    pub filename: String,
    pub text_chars: usize,
    #[serde(default, skip_serializing_if = "is_zero")]
    pub text_offset: usize,
}

fn is_zero(value: &usize) -> bool {
    *value == 0
}

use id3::{
    frame::{Picture, PictureType},
    Tag, TagLike, Version,
};

// Far above the library's normal 80 KB thumbnail budget, but bounded
// independently of compressed image dimensions on constrained devices.
const MAX_COVER_BYTES: u64 = 16 * 1024 * 1024;
const MAX_DECODE_BYTES: u64 = 64 * 1024 * 1024;

/// A front cover whose container, dimensions and decoded size were checked once,
/// ready to be attached to any number of chapter files.
#[derive(Debug, Clone, PartialEq, Eq)]
pub struct CoverArt {
    mime: &'static str,
    bytes: Vec<u8>,
}

impl CoverArt {
    pub fn prepare(bytes: Vec<u8>) -> Result<Self, AudioError> {
        if bytes.len() as u64 > MAX_COVER_BYTES {
            return Err(invalid_audio("cover exceeds compressed image budget"));
        }
        let format = image::guess_format(&bytes)
            .map_err(|error| AudioError::Validation(format!("invalid cover: {error}")))?;
        let mime = match format {
            image::ImageFormat::Jpeg => "image/jpeg",
            image::ImageFormat::Png => "image/png",
            image::ImageFormat::WebP => "image/webp",
            image::ImageFormat::Bmp => "image/bmp",
            image::ImageFormat::Gif => "image/gif",
            image::ImageFormat::Tiff => "image/tiff",
            _ => return Err(invalid_audio("unsupported cover image format")),
        };
        validate_cover_container(&bytes, format)?;
        if format == image::ImageFormat::Tiff {
            // The previous stream-copy path retained TIFF's original color model.
            // Image's RGB adapter rejects valid subsampled YCbCr TIFF. Validate
            // its bounded directories and payload extents, then retain its bytes;
            // cover attachment does not require color conversion or decompression.
            super::cover_tiff_validation::validate_tiff_cover(&bytes)?;
        } else {
            use image::ImageDecoder;
            let mut reader = image::ImageReader::with_format(io::Cursor::new(&bytes), format);
            let mut limits = image::Limits::default();
            limits.max_image_width = Some(8192);
            limits.max_image_height = Some(8192);
            limits.max_alloc = Some(MAX_DECODE_BYTES);
            reader.limits(limits);
            let decoder = reader
                .into_decoder()
                .map_err(|error| invalid_audio(format!("invalid cover: {error}")))?;
            if decoder.total_bytes() > MAX_DECODE_BYTES {
                return Err(invalid_audio("cover exceeds decoded image budget"));
            }
            image::DynamicImage::from_decoder(decoder)
                .map_err(|error| invalid_audio(format!("invalid cover: {error}")))?;
        }
        Ok(Self { mime, bytes })
    }

    /// Whether `audio` already carries exactly this front cover, judged from its
    /// leading tag alone, without decoding audio.
    pub fn is_embedded_in(&self, audio: &Path) -> bool {
        Tag::read_from_path(audio).is_ok_and(|tag| {
            tag.pictures().any(|picture| {
                picture.picture_type == PictureType::CoverFront
                    && picture.mime_type == self.mime
                    && picture.data == self.bytes
            })
        })
    }
}

pub fn embed_cover(input: &Path, cover: &Path) -> Result<(), AudioError> {
    let source = File::open(cover)?;
    if source.metadata()?.len() > MAX_COVER_BYTES {
        return Err(invalid_audio("cover exceeds compressed image budget"));
    }
    let mut bytes = Vec::new();
    source.take(MAX_COVER_BYTES + 1).read_to_end(&mut bytes)?;
    embed_cover_art(input, &CoverArt::prepare(bytes)?)
}

/// Replace the front cover of published audio, decoding it before and after the
/// tag rewrite and publishing the result atomically.
pub fn embed_cover_art(input: &Path, art: &CoverArt) -> Result<(), AudioError> {
    if native_audio_info(input)?.is_none() {
        return Err(invalid_audio("unsupported audio format or codec"));
    }
    let Some(tag) = cover_tag(input, art)? else {
        return Err(invalid_audio("cover embedding requires MPEG or WAVE audio"));
    };
    let parent = input.parent().unwrap_or_else(|| Path::new("."));
    let temporary = tempfile::NamedTempFile::new_in(parent)?;
    fs::copy(input, temporary.path())?;
    tag.write_to_path(temporary.path(), Version::Id3v24)
        .map_err(|error| AudioError::Validation(format!("cannot write audio metadata: {error}")))?;
    validate_audio(temporary.path(), 100)?;
    temporary.as_file().sync_all()?;
    temporary
        .persist(input)
        .map_err(|error| AudioError::Io(error.error))?;
    #[cfg(unix)]
    File::open(parent)?.sync_all()?;
    Ok(())
}

/// Attach the cover to chapter audio still in its private staging file, before
/// the chapter is published. Its frames were just assembled and bounds-checked,
/// so only the leading tag is rewritten, in place and without an audio decode.
/// Audio that is neither MPEG nor WAVE is left for [`embed_cover_art`] to judge.
pub fn embed_cover_in_staged_audio(input: &Path, art: &CoverArt) -> Result<(), AudioError> {
    if let Some(tag) = cover_tag(input, art)? {
        tag.write_to_path(input, Version::Id3v24).map_err(|error| {
            AudioError::Validation(format!("cannot write audio metadata: {error}"))
        })?;
    }
    Ok(())
}

/// The tag `input` should carry with `art` as its only front cover, or `None`
/// when the container takes no ID3 tag.
fn cover_tag(input: &Path, art: &CoverArt) -> Result<Option<Tag>, AudioError> {
    // ID3 frames belong to MPEG and RIFF/WAVE audio. Other decodable containers
    // carry their own metadata model and would only gain a foreign leading tag.
    let mut container = [0u8; 12];
    let count = File::open(input)?.read(&mut container)?;
    let is_wave = count >= 12 && &container[..4] == b"RIFF" && &container[8..12] == b"WAVE";
    let is_mpeg = count >= 3
        && (container.starts_with(b"ID3") || (container[0] == 0xff && container[1] & 0xe0 == 0xe0));
    if !is_wave && !is_mpeg {
        return Ok(None);
    }
    let mut tag = match Tag::read_from_path(input) {
        Ok(tag) => tag,
        Err(error) if matches!(error.kind, id3::ErrorKind::NoTag) => Tag::new(),
        Err(error) => {
            return Err(AudioError::Validation(format!(
                "invalid audio metadata: {error}"
            )))
        }
    };
    tag.remove_picture_by_type(PictureType::CoverFront);
    tag.add_frame(Picture {
        mime_type: art.mime.into(),
        picture_type: PictureType::CoverFront,
        description: "Cover".into(),
        data: art.bytes.clone(),
    });
    Ok(Some(tag))
}
