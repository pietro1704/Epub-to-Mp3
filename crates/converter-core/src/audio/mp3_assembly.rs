//! Finalize independently encoded MPEG segments as one seekable stream.
use super::{
    audio_validation::invalid_audio,
    mpeg_frame_validation::{mpeg_info_counts, validate_mpeg_bounds},
    AudioError,
};
use std::{
    fs::File,
    io::{Read, Seek, SeekFrom, Write},
    path::{Path, PathBuf},
};

/// A bounded header check avoids rescanning every healthy chapter on queue
/// mounting. This is a repair decision, not a replacement for audio validation.
pub fn mp3_needs_finalization(path: &Path) -> Result<bool, AudioError> {
    let mut file = File::open(path)?;
    let mut start = 0;
    let mut end = file.metadata()?.len();
    let mut bytes = [0; 10];
    if file.read(&mut bytes)? < 10 {
        return Ok(false);
    }
    if &bytes[..3] == b"ID3" {
        if bytes[6..].iter().any(|b| b & 0x80 != 0) {
            return Err(invalid_audio("Invalid ID3 extent"));
        }
        start = 10
            + bytes[6..]
                .iter()
                .fold(0u64, |size, byte| size * 128 + u64::from(*byte));
        if bytes[3] == 4 && bytes[5] & 0x10 != 0 {
            start += 10;
        }
    } else if bytes[0] != 0xff {
        return Ok(false);
    }
    if end >= 128 {
        file.seek(SeekFrom::Start(end - 128))?;
        let mut tag = [0; 3];
        file.read_exact(&mut tag)?;
        if &tag == b"TAG" {
            end -= 128;
        }
    }
    if end >= 32 {
        file.seek(SeekFrom::Start(end - 32))?;
        let mut footer = [0; 32];
        file.read_exact(&mut footer)?;
        if &footer[..8] == b"APETAGEX" {
            let size = u64::from(u32::from_le_bytes(footer[12..16].try_into().unwrap()));
            if size < 32 || size > end {
                return Err(invalid_audio("Invalid APE extent"));
            }
            end -= size;
            if end >= 32 {
                file.seek(SeekFrom::Start(end - 32))?;
                let mut header = [0; 8];
                file.read_exact(&mut header)?;
                if &header == b"APETAGEX" {
                    end -= 32;
                }
            }
        }
    }
    if end < start + 4 {
        return Err(invalid_audio("Truncated MPEG audio"));
    }
    file.seek(SeekFrom::Start(start))?;
    let mut bytes = [0; 4];
    file.read_exact(&mut bytes)?;
    let header =
        rusty_mp3::header::FrameHeader::parse(bytes).map_err(|e| invalid_audio(e.to_string()))?;
    let counts = mpeg_info_counts(
        &mut file,
        start,
        header.frame_size() as u64,
        u32::from_be_bytes(bytes),
    )?;
    Ok(!counts.is_some_and(|counts| counts.declares_extent(end - start)))
}

/// Drop a leading Info/Xing frame: a streamed chunk is part of a longer stream, so its own
/// duration header would declare only that chunk and end playback early on ExoPlayer.
pub fn strip_duration_header(bytes: &[u8]) -> std::borrow::Cow<'_, [u8]> {
    use std::borrow::Cow;
    let start = if bytes.starts_with(b"ID3") && bytes.len() >= 10 {
        let size = bytes[6..10]
            .iter()
            .fold(0usize, |total, byte| total << 7 | usize::from(byte & 0x7f));
        10 + size
    } else {
        0
    };
    let Some(head) = bytes.get(start..start + 4) else {
        return Cow::Borrowed(bytes);
    };
    let Ok(header) = rusty_mp3::header::FrameHeader::parse(head.try_into().unwrap()) else {
        return Cow::Borrowed(bytes);
    };
    let length = header.frame_size();
    let tag = start + 4 + header.side_info_len();
    let marker = |at: usize| bytes.get(at..at + 4);
    let metadata = matches!(marker(tag), Some(b"Info" | b"Xing"))
        || header.crc_protected && matches!(marker(tag + 2), Some(b"Info" | b"Xing"));
    if metadata && bytes.len() >= start + length {
        // Outer tags (such as the speech alignment) stay; only the Info frame goes.
        Cow::Owned([&bytes[..start], &bytes[start + length..]].concat())
    } else {
        Cow::Borrowed(bytes)
    }
}

/// Preserve audio frame payloads and outer tags, replacing per-segment duration
/// headers with a single aggregate Xing header. Publication is atomic; invalid
/// input never replaces the retained file. No external encoder is required.
pub fn finalize_mp3(path: &Path) -> Result<bool, AudioError> {
    if !mp3_needs_finalization(path)? {
        return Ok(false);
    }
    let mut input = File::open(path)?;
    let mut signature = [0; 3];
    if input.read(&mut signature)? < 3 || (signature != *b"ID3" && signature[0] != 0xff) {
        return Ok(false); // Other supported audio formats are not MPEG assembly.
    }
    let segments = validate_mpeg_bounds(&mut input)?;
    if segments.len() == 1 {
        return Ok(false);
    }
    let alignment = crate::speech_alignment::collect(&mut input)?;
    let mut frames = Vec::new();
    let mut format = None;
    let mut prototype = None;
    for segment in &segments {
        let mut position = segment.start;
        while position < segment.start + segment.length {
            input.seek(SeekFrom::Start(position))?;
            let mut bytes = [0; 4];
            input.read_exact(&mut bytes)?;
            let header = rusty_mp3::header::FrameHeader::parse(bytes)
                .map_err(|e| invalid_audio(format!("Invalid MPEG frame: {e}")))?;
            let bits = u32::from_be_bytes(bytes);
            let identity = bits & 0x001e0cc0; // Version, layer, rate and channel mode.
            if format.is_some_and(|value| value != identity) {
                return Err(invalid_audio(
                    "Cannot assemble MPEG segments with different formats",
                ));
            }
            format = Some(identity);
            let length = header.frame_size();
            let tag = 4 + header.side_info_len();
            let mut marker = [0; 4];
            input.seek(SeekFrom::Start(position + tag as u64))?;
            input.read_exact(&mut marker)?;
            let mut metadata = marker == *b"Info" || marker == *b"Xing";
            if !metadata && header.crc_protected {
                input.seek(SeekFrom::Start(position + tag as u64 + 2))?;
                input.read_exact(&mut marker)?;
                metadata = marker == *b"Info" || marker == *b"Xing";
            }
            if prototype.is_none() {
                // A metadata-only frame has no audio CRC or reservoir payload.
                let mut frame = vec![0; length];
                frame[..4].copy_from_slice(&(bits | (1 << 16)).to_be_bytes());
                if tag + 116 > length {
                    return Err(invalid_audio("MPEG metadata frame too short"));
                }
                prototype = Some((frame, tag));
            }
            if !metadata {
                frames.push((position, length));
            }
            position += length as u64;
        }
    }
    let (mut metadata, tag) = prototype.ok_or_else(|| invalid_audio("No MPEG frames"))?;
    let count = u32::try_from(frames.len()).map_err(|_| invalid_audio("Too many MPEG frames"))?;
    let bytes = frames
        .iter()
        .try_fold(metadata.len() as u64, |sum, (_, len)| {
            sum.checked_add(*len as u64)
        })
        .and_then(|sum| u32::try_from(sum).ok())
        .ok_or_else(|| invalid_audio("MPEG stream exceeds Xing size limit"))?;
    metadata[tag..tag + 4].copy_from_slice(b"Xing");
    metadata[tag + 4..tag + 8].copy_from_slice(&7u32.to_be_bytes());
    metadata[tag + 8..tag + 12].copy_from_slice(&count.to_be_bytes());
    metadata[tag + 12..tag + 16].copy_from_slice(&bytes.to_be_bytes());
    let mut offset = metadata.len() as u64;
    let mut bucket = 0;
    for (index, (_, length)) in frames.iter().enumerate() {
        while bucket < 100 && index >= frames.len() * bucket / 100 {
            metadata[tag + 16 + bucket] = (offset * 256 / u64::from(bytes)).min(255) as u8;
            bucket += 1;
        }
        offset += *length as u64;
    }
    let mut pending = tempfile::NamedTempFile::new_in(path.parent().unwrap_or(Path::new(".")))?;
    input.seek(SeekFrom::Start(0))?;
    if alignment.is_empty() {
        std::io::copy(&mut (&mut input).take(segments[0].start), &mut pending)?;
    } else {
        if segments[0].start > 32 * 1024 * 1024 {
            return Err(invalid_audio("Outer metadata exceeds its budget"));
        }
        let mut leading = vec![0; segments[0].start as usize];
        input.read_exact(&mut leading)?;
        pending.write_all(
            &crate::speech_alignment::merge_tag(&alignment, &leading).map_err(invalid_audio)?,
        )?;
    }
    pending.write_all(&metadata)?;
    for (position, length) in frames {
        input.seek(SeekFrom::Start(position))?;
        std::io::copy(&mut (&mut input).take(length as u64), &mut pending)?;
    }
    let last = segments.last().unwrap();
    input.seek(SeekFrom::Start(last.start + last.length))?;
    std::io::copy(&mut input, &mut pending)?;
    pending.as_file_mut().sync_all()?;
    validate_mpeg_bounds(pending.as_file_mut())?;
    pending
        .as_file()
        .set_permissions(input.metadata()?.permissions())?;
    // Windows cannot replace the destination while this reader holds it open.
    drop(input);
    pending.persist(path).map_err(|error| error.error)?;
    Ok(true)
}

/// Join independently encoded MPEG segments into ONE stream whose aggregate Info/Xing
/// header declares every frame. Streamed chunks are decoded on their own, and Apple
/// decoders take the length from the first header, so a second header-bearing stream
/// would play past the declared length.
pub fn join_mp3_segments(parts: &[&[u8]]) -> Result<Vec<u8>, AudioError> {
    join_mp3_segments_with(parts, finalize_mp3)
}

fn join_mp3_segments_with(
    parts: &[&[u8]],
    finalize: impl FnOnce(&Path) -> Result<bool, AudioError>,
) -> Result<Vec<u8>, AudioError> {
    join_mp3_segments_in(parts, &scratch_directories(), finalize)
}

/// Directories the join may keep its scratch file in, best first. The system one is not always
/// writable: Android's default (`/data/local/tmp`) is closed to app UIDs, and under ABI
/// translation the app's `TMPDIR` does not reach the translated libc. On Android the app's own
/// cache directory (named by the process, which is the package name) is the fallback.
fn scratch_directories() -> Vec<PathBuf> {
    let mut directories = vec![std::env::temp_dir()];
    #[cfg(target_os = "android")]
    if let Ok(cmdline) = std::fs::read("/proc/self/cmdline") {
        let name = cmdline.split(|byte| *byte == 0).next().unwrap_or_default();
        // A secondary process is named `package:suffix`.
        let name = String::from_utf8_lossy(name);
        let package = name.split(':').next().unwrap_or_default();
        if !package.is_empty() {
            directories.push(PathBuf::from(format!("/data/user/0/{package}/cache")));
            directories.push(PathBuf::from(format!("/data/data/{package}/cache")));
        }
    }
    directories
}

fn join_mp3_segments_in(
    parts: &[&[u8]],
    directories: &[PathBuf],
    finalize: impl FnOnce(&Path) -> Result<bool, AudioError>,
) -> Result<Vec<u8>, AudioError> {
    if let [only] = parts {
        return Ok(only.to_vec());
    }
    let mut failure = None;
    let mut scratch = None;
    for directory in directories {
        match tempfile::Builder::new().tempfile_in(directory) {
            Ok(file) => {
                scratch = Some(file);
                break;
            }
            Err(error) => failure = Some(error),
        }
    }
    let mut joined = match scratch {
        Some(file) => file,
        None => {
            return Err(failure
                .unwrap_or_else(|| std::io::Error::other("no scratch directory"))
                .into())
        }
    };
    // The handle is closed (`into_temp_path`) BEFORE `finalize` replaces the file by an atomic
    // rename: Windows refuses to rename over, or delete, a file that still has an open handle
    // (`Access is denied`, os error 5). The path still deletes the file when it is dropped.
    let path = {
        for part in parts {
            joined.write_all(part)?;
        }
        joined.as_file_mut().sync_all()?;
        joined.into_temp_path()
    };
    finalize(&path)?;
    let mut bytes = Vec::new();
    File::open(&path)?.read_to_end(&mut bytes)?;
    Ok(bytes)
}

#[cfg(test)]
mod tests {
    use super::*;
    const AUDIO: &[u8] = include_bytes!("../../../../tests/fixtures/audio/mono-24000-48k-info.mp3");

    /// A streamed chunk is one piece of a longer stream. Its own Info/Xing frame declares only
    /// that piece's frame count, which makes Android's ExoPlayer end playback after the first
    /// chunk (the A8 "stuck in state=2" defect).
    #[test]
    fn a_streamed_chunk_carries_no_duration_header_of_its_own() {
        let first = rusty_mp3::header::FrameHeader::parse(AUDIO[..4].try_into().unwrap()).unwrap();
        let stripped = strip_duration_header(AUDIO);
        assert_eq!(&*stripped, &AUDIO[first.frame_size()..]);
        // Already header-free audio and non-MPEG bytes pass through unchanged.
        assert_eq!(strip_duration_header(&stripped), stripped);
        // An outer ID3 tag is kept: only the Info frame after it goes.
        let tagged = [b"ID3\x03\0\0\0\0\0\x04".as_slice(), b"tag!", AUDIO].concat();
        assert_eq!(
            &*strip_duration_header(&tagged),
            &[&tagged[..14], &AUDIO[first.frame_size()..]].concat()
        );
        assert_eq!(&*strip_duration_header(b"RIFF....WAVE"), b"RIFF....WAVE");
    }

    #[test]
    fn aggregate_headers_cover_every_audio_frame_without_reencoding() {
        let root = tempfile::tempdir().unwrap();
        let path = root.path().join("chapter.mp3");
        std::fs::write(&path, [AUDIO, AUDIO, AUDIO].concat()).unwrap();
        assert!(finalize_mp3(&path).unwrap());
        let bytes = std::fs::read(&path).unwrap();
        assert_eq!(
            validate_mpeg_bounds(&mut File::open(&path).unwrap())
                .unwrap()
                .len(),
            1
        );
        let first = rusty_mp3::header::FrameHeader::parse(AUDIO[..4].try_into().unwrap()).unwrap();
        assert_eq!(
            &bytes[first.frame_size()..],
            AUDIO[first.frame_size()..].repeat(3)
        );
        assert!(!finalize_mp3(&path).unwrap());
        // Optional real Apple-decoder evidence uses only local diagnostic paths.
        if let Some(output) = std::env::var_os("EPUB_MP3_ASSEMBLY_TEST_OUTPUT") {
            std::fs::copy(&path, output).unwrap();
        }
    }

    /// Windows refuses to replace or rename a file that still has an open handle in this process
    /// (`Access is denied`, os error 5): `finalize_mp3` replaces the file it is given by an atomic
    /// rename, so the join must have closed every handle of its own on it by then. Linux does not
    /// refuse, so the open descriptors of this process are inspected instead.
    #[cfg(target_os = "linux")]
    #[test]
    fn joining_never_holds_the_file_open_while_it_is_replaced() {
        let held = std::cell::Cell::new(None);
        let joined = join_mp3_segments_with(&[AUDIO, AUDIO], |path| {
            let open = std::fs::read_dir("/proc/self/fd")
                .unwrap()
                .filter_map(|entry| std::fs::read_link(entry.ok()?.path()).ok())
                .any(|target| target == path);
            held.set(Some(open));
            finalize_mp3(path)
        })
        .unwrap();
        assert_eq!(
            held.get(),
            Some(false),
            "the temporary file must be closed before it is replaced (Windows os error 5)"
        );
        assert!(joined.len() > AUDIO.len());
    }

    /// Android's native temporary directory (`/data/local/tmp`) is not writable by an app, and
    /// under ABI translation the app's `TMPDIR` does not reach the translated libc: the narration
    /// pause join failed there with `Permission denied (os error 13)`. The join tries the next
    /// scratch directory instead of failing.
    #[test]
    fn joining_falls_back_to_a_writable_scratch_directory() {
        let root = tempfile::tempdir().unwrap();
        let unusable = root.path().join("missing").join("tmp");
        let joined = join_mp3_segments_in(
            &[AUDIO, AUDIO],
            &[unusable, root.path().to_path_buf()],
            finalize_mp3,
        )
        .unwrap();
        assert!(joined.len() > AUDIO.len());
        assert!(
            std::fs::read_dir(root.path()).unwrap().next().is_none(),
            "the scratch file is removed once the join is done"
        );
    }

    #[test]
    fn joining_reports_the_failure_when_no_scratch_directory_is_writable() {
        let root = tempfile::tempdir().unwrap();
        let error = join_mp3_segments_in(
            &[AUDIO, AUDIO],
            &[root.path().join("a"), root.path().join("b")],
            finalize_mp3,
        )
        .unwrap_err();
        assert!(matches!(error, AudioError::Io(_)), "{error}");
    }

    #[test]
    fn truncated_or_mismatched_metadata_preserves_original_bytes() {
        let root = tempfile::tempdir().unwrap();
        let path = root.path().join("chapter.mp3");
        let mut bytes = [AUDIO, AUDIO].concat();
        bytes.pop();
        std::fs::write(&path, &bytes).unwrap();
        assert!(finalize_mp3(&path).is_err());
        assert_eq!(std::fs::read(path).unwrap(), bytes);
    }
}
