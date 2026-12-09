//! Finalize independently encoded MPEG segments as one seekable stream.
use super::{
    audio_validation::invalid_audio,
    mpeg_frame_validation::{
        mpeg_info_counts, validate_mpeg_bounds, walk_mpeg_bounds, FrameWalk, MpegSegment,
    },
    AudioError,
};
use std::{
    fs::File,
    io::{Read, Seek, SeekFrom, Write},
    path::Path,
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
    finalize_mp3_inner(path, true)
}

/// Same aggregate Xing assembly for a private staging file whose caller runs
/// one durable `sync_all` when publishing the finished chapter artifact.
pub(crate) fn finalize_mp3_staged(path: &Path) -> Result<bool, AudioError> {
    finalize_mp3_inner(path, false)
}

fn finalize_mp3_inner(path: &Path, sync: bool) -> Result<bool, AudioError> {
    if !mp3_needs_finalization(path)? {
        return Ok(false);
    }
    let mut input = File::open(path)?;
    let Some(assembly) = plan_assembly(&mut input)? else {
        return Ok(false);
    };
    let mut pending = tempfile::NamedTempFile::new_in(path.parent().unwrap_or(Path::new(".")))?;
    write_assembly(&mut input, &assembly, &mut pending)?;
    if sync {
        crate::cache::sync_file(pending.as_file())?;
    }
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
///
/// The join runs over the given buffers: no scratch file, no fsync and no read-back.
/// A narration pause is joined to every paused segment, so this is on the synthesis
/// hot path, and some app sandboxes (Android under ABI translation) have no writable
/// system temp directory at all.
pub fn join_mp3_segments(parts: &[&[u8]]) -> Result<Vec<u8>, AudioError> {
    if parts.len() < 2 {
        return Ok(parts.concat());
    }
    let mut input = Slices::new(parts);
    let Some(assembly) = plan_assembly(&mut input)? else {
        return Ok(parts.concat()); // Not MPEG assembly (as `finalize_mp3` leaves it).
    };
    let mut joined = Vec::with_capacity(usize::try_from(input.len).unwrap_or_default());
    write_assembly(&mut input, &assembly, &mut joined)?;
    validate_mpeg_bounds(&mut std::io::Cursor::new(joined.as_slice()))?;
    Ok(joined)
}

/// [`join_mp3_segments`] over files, streamed into `output`: only frame offsets are
/// held in memory, never the audio, so exporting a whole book stays bounded.
pub fn join_mp3_files<W: Write>(paths: &[&Path], output: &mut W) -> Result<(), AudioError> {
    let mut input = Files::open(paths)?;
    match paths.len() {
        0 | 1 => {}
        _ => {
            if let Some(mut assembly) = plan_assembly(&mut input)? {
                // Chapter coordinates mean nothing in a file that joins several chapters.
                assembly.narration.timeline.clear();
                return write_assembly(&mut input, &assembly, output);
            }
        }
    }
    input.seek(SeekFrom::Start(0))?;
    std::io::copy(&mut input, output)?;
    Ok(())
}

/// Where the audio frames are and the aggregate header that replaces the per-segment ones.
struct Assembly {
    segments: Vec<MpegSegment>,
    narration: crate::speech_alignment::Narration,
    frames: Vec<(u64, usize)>,
    metadata: Vec<u8>,
}

/// `None` when the input is not a multi-segment MPEG stream and stays as it is.
fn plan_assembly<R: Read + Seek>(input: &mut R) -> Result<Option<Assembly>, AudioError> {
    input.seek(SeekFrom::Start(0))?;
    let mut signature = [0; 3];
    if input.read(&mut signature)? < 3 || (signature != *b"ID3" && signature[0] != 0xff) {
        return Ok(None); // Other supported audio formats are not MPEG assembly.
    }
    let input = &mut FrameWalk::new(input)?;
    let segments = walk_mpeg_bounds(input)?;
    if segments.len() == 1 {
        return Ok(None);
    }
    let narration = crate::speech_alignment::collect(input)?;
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
    Ok(Some(Assembly {
        segments,
        narration,
        frames,
        metadata,
    }))
}

fn write_assembly<R: Read + Seek, W: Write>(
    input: &mut R,
    assembly: &Assembly,
    output: &mut W,
) -> Result<(), AudioError> {
    let segments = &assembly.segments;
    let input = &mut FrameWalk::new(input)?;
    input.seek(SeekFrom::Start(0))?;
    if segments[0].start <= 32 * 1024 * 1024 {
        // The narration of all segments replaces what the first segment said about itself.
        let mut leading = vec![0; segments[0].start as usize];
        input.read_exact(&mut leading)?;
        output.write_all(
            &assembly
                .narration
                .merge_tag(leading)
                .map_err(invalid_audio)?,
        )?;
    } else if assembly.narration.passages.is_empty() {
        std::io::copy(&mut (&mut *input).take(segments[0].start), output)?;
    } else {
        return Err(invalid_audio("Outer metadata exceeds its budget"));
    }
    output.write_all(&assembly.metadata)?;
    for (position, length) in &assembly.frames {
        input.seek(SeekFrom::Start(*position))?;
        std::io::copy(&mut (&mut *input).take(*length as u64), output)?;
    }
    let last = segments.last().unwrap();
    input.seek(SeekFrom::Start(last.start + last.length))?;
    std::io::copy(input, output)?;
    Ok(())
}

/// Files read as one seekable stream. Each part remembers its own cursor, so a
/// forward read within the part costs no extra seek.
struct Files {
    parts: Vec<(File, u64, u64)>,
    cursors: Vec<u64>,
    len: u64,
    position: u64,
}

impl Files {
    fn open(paths: &[&Path]) -> std::io::Result<Self> {
        let mut parts = Vec::with_capacity(paths.len());
        let mut start = 0;
        for path in paths {
            let file = File::open(path)?;
            let length = file.metadata()?.len();
            parts.push((file, start, length));
            start += length;
        }
        Ok(Self {
            cursors: vec![0; parts.len()],
            parts,
            len: start,
            position: 0,
        })
    }
}

impl Read for Files {
    fn read(&mut self, buffer: &mut [u8]) -> std::io::Result<usize> {
        let index = self
            .parts
            .partition_point(|(_, start, length)| start + length <= self.position);
        let Some((file, start, length)) = self.parts.get_mut(index) else {
            return Ok(0);
        };
        let offset = self.position - *start;
        if self.cursors[index] != offset {
            file.seek(SeekFrom::Start(offset))?;
        }
        let limit = buffer.len().min((*length - offset) as usize);
        let count = file.read(&mut buffer[..limit])?;
        self.cursors[index] = offset + count as u64;
        self.position += count as u64;
        Ok(count)
    }
}

impl Seek for Files {
    fn seek(&mut self, from: SeekFrom) -> std::io::Result<u64> {
        let target = match from {
            SeekFrom::Start(offset) => Some(offset),
            SeekFrom::End(delta) => self.len.checked_add_signed(delta),
            SeekFrom::Current(delta) => self.position.checked_add_signed(delta),
        };
        self.position = target.ok_or_else(|| {
            std::io::Error::new(std::io::ErrorKind::InvalidInput, "seek before start")
        })?;
        Ok(self.position)
    }
}

/// The parts read as one seekable stream, without concatenating them first.
struct Slices<'a> {
    parts: &'a [&'a [u8]],
    len: u64,
    position: u64,
}

impl<'a> Slices<'a> {
    fn new(parts: &'a [&'a [u8]]) -> Self {
        let len = parts.iter().map(|part| part.len() as u64).sum();
        Self {
            parts,
            len,
            position: 0,
        }
    }
}

impl Read for Slices<'_> {
    fn read(&mut self, buffer: &mut [u8]) -> std::io::Result<usize> {
        let mut start = 0;
        for part in self.parts {
            let end = start + part.len() as u64;
            if self.position < end {
                let from = (self.position - start) as usize;
                let count = buffer.len().min(part.len() - from);
                buffer[..count].copy_from_slice(&part[from..from + count]);
                self.position += count as u64;
                return Ok(count);
            }
            start = end;
        }
        Ok(0)
    }
}

impl Seek for Slices<'_> {
    fn seek(&mut self, from: SeekFrom) -> std::io::Result<u64> {
        let target = match from {
            SeekFrom::Start(offset) => Some(offset),
            SeekFrom::End(delta) => self.len.checked_add_signed(delta),
            SeekFrom::Current(delta) => self.position.checked_add_signed(delta),
        };
        self.position = target.ok_or_else(|| {
            std::io::Error::new(std::io::ErrorKind::InvalidInput, "seek before start")
        })?;
        Ok(self.position)
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    const AUDIO: &[u8] = include_bytes!("../../../../tests/fixtures/audio/mono-24000-48k-info.mp3");

    /// Counts the reads and seeks that reach the underlying file.
    struct CountingReader {
        inner: std::io::Cursor<Vec<u8>>,
        calls: usize,
    }

    impl Read for CountingReader {
        fn read(&mut self, buf: &mut [u8]) -> std::io::Result<usize> {
            self.calls += 1;
            self.inner.read(buf)
        }
    }

    impl Seek for CountingReader {
        fn seek(&mut self, position: SeekFrom) -> std::io::Result<u64> {
            self.calls += 1;
            self.inner.seek(position)
        }
    }

    /// A one-hour chapter has about 150 000 frames: walking them must not cost
    /// a seek and a read per header on the file itself.
    #[test]
    fn frame_walks_read_the_file_in_blocks() {
        let data = AUDIO.repeat(40);
        let header = rusty_mp3::header::FrameHeader::parse(AUDIO[..4].try_into().unwrap()).unwrap();
        let frames = data.len() / header.frame_size();
        let mut file = CountingReader {
            inner: std::io::Cursor::new(data),
            calls: 0,
        };
        assert_eq!(validate_mpeg_bounds(&mut file).unwrap().len(), 40);
        assert!(
            file.calls * 20 < frames,
            "validating {frames} frames made {} file calls",
            file.calls
        );
        file.calls = 0;
        let assembly = plan_assembly(&mut file).unwrap().unwrap();
        assert!(
            file.calls * 20 < frames,
            "planning {frames} frames made {} file calls",
            file.calls
        );
        file.calls = 0;
        write_assembly(&mut file, &assembly, &mut Vec::new()).unwrap();
        assert!(
            file.calls * 20 < frames,
            "writing {frames} frames made {} file calls",
            file.calls
        );
    }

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

    /// The in-memory join and the file finalizer share one assembly: same bytes out.
    #[test]
    fn joining_in_memory_matches_finalizing_the_concatenated_file() {
        let root = tempfile::tempdir().unwrap();
        let path = root.path().join("chapter.mp3");
        let tagged = [b"ID3\x03\0\0\0\0\0\x04".as_slice(), b"tag!", AUDIO].concat();
        for parts in [vec![AUDIO, AUDIO], vec![tagged.as_slice(), AUDIO, AUDIO]] {
            std::fs::write(&path, parts.concat()).unwrap();
            assert!(finalize_mp3(&path).unwrap());
            assert_eq!(
                join_mp3_segments(&parts).unwrap(),
                std::fs::read(&path).unwrap()
            );
        }
        assert_eq!(join_mp3_segments(&[AUDIO]).unwrap(), AUDIO);
        assert_eq!(join_mp3_segments(&[b"RIFF", b"WAVE"]).unwrap(), b"RIFFWAVE");
    }

    /// Streaming the join from files writes the same bytes as joining buffers.
    #[test]
    fn joining_files_matches_joining_buffers() {
        let root = tempfile::tempdir().unwrap();
        let tagged = [b"ID3\x03\0\0\0\0\0\x04".as_slice(), b"tag!", AUDIO].concat();
        for parts in [
            vec![AUDIO],
            vec![AUDIO, AUDIO, AUDIO],
            vec![tagged.as_slice(), AUDIO],
            vec![b"RIFF".as_slice(), b"WAVE".as_slice()],
        ] {
            let paths: Vec<_> = parts
                .iter()
                .enumerate()
                .map(|(index, part)| {
                    let path = root.path().join(format!("{index}.mp3"));
                    std::fs::write(&path, part).unwrap();
                    path
                })
                .collect();
            let paths: Vec<&Path> = paths.iter().map(|path| path.as_path()).collect();
            let mut streamed = Vec::new();
            join_mp3_files(&paths, &mut streamed).unwrap();
            assert_eq!(streamed, join_mp3_segments(&parts).unwrap());
        }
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
