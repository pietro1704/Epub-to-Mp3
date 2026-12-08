//! Immutable content-addressed segments. This cache never owns chapter artifacts.
use crate::{
    cache,
    pcm::ValidatedMp3,
    speech_alignment::SentenceMark,
    tts_session::{AudioFormat, ResolvedIdentity, MAX_SEGMENT_BYTES},
};
use serde::{Deserialize, Serialize};
use std::{
    fs, io,
    path::{Path, PathBuf},
};

const BUDGET_BYTES: u64 = 128 * 1024 * 1024;

#[derive(Serialize, Deserialize)]
struct Receipt {
    key: String,
    sha256: String,
    bytes: usize,
    #[serde(default, skip_serializing_if = "Vec::is_empty")]
    marks: Vec<SentenceMark>,
}

pub(super) fn key(
    book: &str,
    language: &str,
    text: &str,
    identity: &ResolvedIdentity,
    silence: crate::tts_preferences::SilenceTrim,
) -> Option<String> {
    let source = serde_json::to_string(&(book, language, text)).ok()?;
    let material = crate::tts_session::cache_material(
        &source,
        "speech-segment-v1",
        identity,
        &AudioFormat::Mp3,
        silence,
    )
    .ok()?;
    Some(cache::sha256_bytes(material.as_bytes()))
}

pub(super) struct SegmentAudioCache {
    root: PathBuf,
    /// Bytes the cache held after the last scan plus what this handle stored since.
    /// Other writers make it approximate; the next scan past the budget corrects it.
    total: std::sync::Mutex<Option<u64>>,
    #[cfg(test)]
    scans: std::sync::atomic::AtomicUsize,
}

impl SegmentAudioCache {
    pub fn new(cache_root: &Path) -> Self {
        Self {
            root: cache_root.join("speech-segments-v1"),
            total: Default::default(),
            #[cfg(test)]
            scans: Default::default(),
        }
    }

    fn safe_root(&self) -> bool {
        fs::symlink_metadata(&self.root).is_ok_and(|metadata| metadata.file_type().is_dir())
            && fs::canonicalize(&self.root).is_ok_and(|path| {
                fs::canonicalize(self.root.parent().unwrap())
                    .is_ok_and(|parent| path.parent() == Some(parent.as_path()))
            })
    }

    fn directory(&self, key: &str) -> Option<PathBuf> {
        (key.len() == 64 && key.bytes().all(|byte| byte.is_ascii_hexdigit()))
            .then(|| self.root.join(key))
    }

    /// A hit is trusted by its digest: [`Self::store`] accepts only validated bytes and
    /// records their SHA-256, so matching bytes need no second decode.
    pub fn load(&self, key: &str) -> Option<(ValidatedMp3, Vec<SentenceMark>)> {
        if !self.safe_root() {
            return None;
        }
        let directory = self.directory(key)?;
        if !fs::symlink_metadata(&directory).ok()?.file_type().is_dir() {
            return None;
        }
        let audio = directory.join("audio.mp3");
        let receipt_file = directory.join("receipt.json");
        for (path, limit) in [
            (&audio, MAX_SEGMENT_BYTES as u64),
            (&receipt_file, 64 * 1024),
        ] {
            let metadata = fs::symlink_metadata(path).ok()?;
            if !metadata.file_type().is_file() || metadata.len() > limit {
                return None;
            }
        }
        let receipt: Receipt = cache::read_json(receipt_file).ok()?;
        let bytes = fs::read(audio).ok()?;
        if receipt.key != key
            || receipt.bytes != bytes.len()
            || receipt.sha256 != cache::sha256_bytes(&bytes)
        {
            return None;
        }
        Some((ValidatedMp3::digest_verified(bytes), receipt.marks))
    }

    /// Whether `directory` already holds these exact bytes, judged by their receipt
    /// and size alone (no audio read or decode).
    fn holds(&self, directory: &Path, key: &str, sha256: &str, length: usize) -> bool {
        let audio = directory.join("audio.mp3");
        fs::symlink_metadata(directory).is_ok_and(|metadata| metadata.file_type().is_dir())
            && fs::symlink_metadata(&audio).is_ok_and(|metadata| {
                metadata.file_type().is_file() && metadata.len() == length as u64
            })
            && cache::read_json::<Receipt>(directory.join("receipt.json")).is_ok_and(|receipt| {
                receipt.key == key && receipt.bytes == length && receipt.sha256 == sha256
            })
    }

    /// Best-effort cache failures never fail a conversion. Publication is called
    /// under the worker's generation lease, after validated synthesis completes.
    pub fn store(&self, key: &str, audio: &ValidatedMp3, marks: &[SentenceMark]) -> io::Result<()> {
        let bytes = audio.as_bytes();
        if bytes.is_empty() || bytes.len() > MAX_SEGMENT_BYTES {
            return Err(io::Error::other("Invalid cached segment"));
        }
        fs::create_dir_all(&self.root)?;
        if !self.safe_root() {
            return Err(io::Error::other("Unsafe segment cache root"));
        }
        let directory = self
            .directory(key)
            .ok_or_else(|| io::Error::other("Invalid segment key"))?;
        let sha256 = cache::sha256_bytes(bytes);
        if self.holds(&directory, key, &sha256, bytes.len()) {
            return Ok(());
        }
        if fs::symlink_metadata(&directory).is_ok_and(|metadata| metadata.file_type().is_dir()) {
            fs::remove_dir_all(&directory)?;
        }
        self.trim(bytes.len() as u64)?;
        let staging = tempfile::Builder::new()
            .prefix(".segment-")
            .tempdir_in(&self.root)?;
        let audio = staging.path().join("audio.mp3");
        fs::write(&audio, bytes)?;
        if cache::cache_fsync_enabled() {
            cache::sync_file(&fs::File::options().write(true).open(&audio)?)?;
        }
        cache::atomic_write_json(
            staging.path().join("receipt.json"),
            &Receipt {
                key: key.to_owned(),
                sha256,
                bytes: bytes.len(),
                marks: marks.to_vec(),
            },
        )
        .map_err(|error| io::Error::other(error.to_string()))?;
        fs::rename(staging.path(), directory)
    }

    /// Scan and evict only when the running total would cross the budget.
    fn trim(&self, incoming: u64) -> io::Result<()> {
        let mut known = self
            .total
            .lock()
            .map_err(|_| io::Error::other("segment cache total lock poisoned"))?;
        if let Some(current) = *known {
            let next = current.saturating_add(incoming);
            if next <= BUDGET_BYTES {
                *known = Some(next);
                return Ok(());
            }
        }
        *known = None;
        #[cfg(test)]
        self.scans
            .fetch_add(1, std::sync::atomic::Ordering::Relaxed);
        let mut entries = Vec::new();
        for entry in fs::read_dir(&self.root)? {
            let entry = entry?;
            let name = entry.file_name().to_string_lossy().to_string();
            if self.directory(&name).is_none() || !entry.file_type()?.is_dir() {
                continue;
            }
            let audio = entry.path().join("audio.mp3");
            if let Ok(metadata) = fs::symlink_metadata(audio) {
                if metadata.file_type().is_file() {
                    entries.push((metadata.modified().ok(), metadata.len(), entry.path()));
                }
            }
        }
        entries.sort_by_key(|(modified, _, _)| *modified);
        let mut total = entries.iter().map(|(_, bytes, _)| bytes).sum::<u64>() + incoming;
        for (_, bytes, path) in entries {
            if total <= BUDGET_BYTES {
                break;
            }
            fs::remove_dir_all(path)?;
            total = total.saturating_sub(bytes);
        }
        *known = Some(total);
        Ok(())
    }
}

#[cfg(test)]
mod tests {
    use super::*;
    #[test]
    fn persistent_audio_is_validated_and_corruption_is_a_miss() {
        let root = tempfile::tempdir().unwrap();
        let cache = SegmentAudioCache::new(root.path());
        let key = "a".repeat(64);
        let samples: Vec<f32> = (0..8000)
            .map(|index| (index as f32 * 0.1).sin() * 0.2)
            .collect();
        let bytes =
            ValidatedMp3::decode(crate::tts_session::encode_pcm_f32(&samples, 16000).unwrap())
                .unwrap();
        cache.store(&key, &bytes, &[]).unwrap();
        assert_eq!(
            SegmentAudioCache::new(root.path()).load(&key),
            Some((bytes, Vec::new()))
        );
        fs::write(
            cache.directory(&key).unwrap().join("audio.mp3"),
            b"corrupted",
        )
        .unwrap();
        assert!(cache.load(&key).is_none());
        assert!(cache.load("../foreign").is_none());
        // Unvalidated bytes cannot reach the cache: they never become `ValidatedMp3`.
        assert!(ValidatedMp3::decode(b"not audio".to_vec()).is_err());
    }

    #[test]
    fn a_new_segment_decodes_at_most_once_and_a_digest_verified_hit_never() {
        let root = tempfile::tempdir().unwrap();
        let cache = SegmentAudioCache::new(root.path());
        let key = "b".repeat(64);
        let pcm: Vec<u8> = (0..16_000)
            .flat_map(|index| (((index as f32 * 0.05).sin() * 8000.0) as i16).to_le_bytes())
            .collect();
        let before = crate::pcm::audio_decodes();
        let mut sink = crate::tts_session::AudioSink::new(
            AudioFormat::Pcm16 {
                sample_rate: 16_000,
                channels: 1,
            },
            MAX_SEGMENT_BYTES,
        );
        sink.write(&pcm).unwrap();
        let (audio, _) = sink.into_marked_mp3().unwrap();
        cache.store(&key, &audio, &[]).unwrap();
        let decodes = crate::pcm::audio_decodes() - before;
        assert!(
            decodes <= 1,
            "a new segment was fully decoded {decodes} times between encode and cache store"
        );
        let before = crate::pcm::audio_decodes();
        assert!(SegmentAudioCache::new(root.path()).load(&key).is_some());
        assert_eq!(
            crate::pcm::audio_decodes() - before,
            0,
            "a cache hit whose digest matches its receipt needs no decode"
        );
    }

    #[test]
    fn storing_many_segments_under_budget_scans_the_directory_at_most_once() {
        let root = tempfile::tempdir().unwrap();
        let cache = SegmentAudioCache::new(root.path());
        let samples: Vec<f32> = (0..800)
            .map(|index| (index as f32 * 0.1).sin() * 0.2)
            .collect();
        let audio =
            ValidatedMp3::decode(crate::tts_session::encode_pcm_f32(&samples, 16000).unwrap())
                .unwrap();
        for index in 0..100 {
            let key = format!("{index:064x}");
            cache.store(&key, &audio, &[]).unwrap();
        }
        assert!(
            cache.scans.load(std::sync::atomic::Ordering::Relaxed) <= 1,
            "100 stores scanned the cache directory {} times",
            cache.scans.load(std::sync::atomic::Ordering::Relaxed)
        );
        assert!(cache.load(&format!("{:064x}", 99)).is_some());
    }

    #[test]
    fn storing_many_segments_does_not_sync_each_chunk() {
        let root = tempfile::tempdir().unwrap();
        let cache = SegmentAudioCache::new(root.path());
        let samples: Vec<f32> = (0..800)
            .map(|index| (index as f32 * 0.1).sin() * 0.2)
            .collect();
        let audio =
            ValidatedMp3::decode(crate::tts_session::encode_pcm_f32(&samples, 16000).unwrap())
                .unwrap();
        let before = cache::sync_all_calls();
        for index in 0..10 {
            let key = format!("{index:064x}");
            cache.store(&key, &audio, &[]).unwrap();
        }
        let syncs = cache::sync_all_calls() - before;
        assert_eq!(
            syncs, 0,
            "storing 10 rebuildable cached chunks called sync_all {syncs} times"
        );
        for index in 0..10 {
            assert!(cache.load(&format!("{index:064x}")).is_some());
        }
    }
}
