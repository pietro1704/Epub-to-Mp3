//! Backup inclusion policy for one entry in the app's library metadata.
use serde::{Deserialize, Serialize};
use serde_json::{Map, Value};

const EXCLUDED_FROM_BACKUP: &str = "excludedFromBackup";

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct Request {
    metadata: Map<String, Value>,
    excluded_from_backup: Option<bool>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Response {
    metadata: Map<String, Value>,
    excluded_from_backup: bool,
}

/// Reads or updates the backup flag in a library entry. Omitting the flag reads
/// the entry. Older entries default to included, and including a book again
/// removes the flag. All other metadata is carried through unchanged.
pub fn book_backup_exclusion_json(request_json: &str) -> Result<String, serde_json::Error> {
    let request: Request = serde_json::from_str(request_json)?;
    let mut metadata = request.metadata;
    let excluded_from_backup = match request.excluded_from_backup {
        Some(true) => {
            metadata.insert(EXCLUDED_FROM_BACKUP.into(), Value::Bool(true));
            true
        }
        Some(false) => {
            metadata.remove(EXCLUDED_FROM_BACKUP);
            false
        }
        None => match metadata.get(EXCLUDED_FROM_BACKUP) {
            None => false,
            Some(Value::Bool(excluded)) => *excluded,
            Some(_) => {
                return Err(serde::de::Error::custom(
                    "library metadata excludedFromBackup must be a boolean",
                ));
            }
        },
    };
    serde_json::to_string(&Response {
        metadata,
        excluded_from_backup,
    })
}

const BACKUP_FORMAT: &str = "epubtomp3-library-backup";
const BACKUP_VERSION: u64 = 1;

/// App preferences with portable meaning: the only ones a backup carries or restores.
pub const BACKUP_SETTING_KEYS: &[&str] = &[
    "audioRate",
    "languageModelChoices.v1",
    "library.requestedColumns.v1",
    "library.sortMode.v1",
    "offlineCacheBudgetBytes",
    "offlineCacheTTLSeconds",
    "pageTurnStyle",
    "playbackResumeRewindLongSeconds",
    "playbackResumeRewindMicroSeconds",
    "playbackResumeRewindShortSeconds",
    "readerAudioTracking",
    "readerAutoScroll",
    "readerColumnWidth",
    "readerCustomColors",
    "readerFontFamily",
    "readerFontSize",
    "readerLayout",
    "readerLineSpacing",
    "readerMargin",
    "readerOverrideAlignment",
    "readerOverrideFontFamily",
    "readerOverrideFontSize",
    "readerOverrideLineSpacing",
    "readerShowPageNumbers",
    "readerTextAlignment",
    "readerTheme",
    "remoteButtonMode",
    "resumePlaybackOnOpen",
    "seekBackwardSeconds",
    "seekForwardSeconds",
    "ttsPreferences",
    "wpm",
];

/// Per-book position fields a backup carries.
pub const BACKUP_POSITION_KEYS: &[&str] = &[
    "readingChapterIndex",
    "readingPageIndex",
    "pdfPageNumber",
    "readingSourceChapter",
    "readingSourceOffset",
    "listeningChapterIndex",
    "listeningSeconds",
    "listeningTextOffset",
    "listeningHeardAt",
    "listeningMovedAfterPause",
];

#[derive(Deserialize)]
#[serde(rename_all = "camelCase")]
struct RestoreRequest {
    manifest: Value,
    existing_book_ids: Vec<String>,
    existing_setting_keys: Vec<String>,
}

fn is_book_id(id: &str) -> bool {
    id.len() == 32 && id.bytes().all(|b| matches!(b, b'0'..=b'9' | b'a'..=b'f'))
}

fn archive_path(id: &str, entry: &Value) -> Option<String> {
    let path = entry.get("filePath")?.as_str()?;
    ["epub", "pdf"]
        .iter()
        .map(|extension| format!("books/{id}.{extension}"))
        .find(|expected| expected == path)
}

/// Plans a restore from a backup manifest: which books to bring back from the
/// archive, their saved positions and the app settings to fill in. Local data
/// wins: a book already in the library keeps its entry and position, and a
/// setting already set locally is not overwritten. Generated audio and speech
/// models are never part of a backup; they are regenerated on demand.
pub fn plan_library_restore_json(request_json: &str) -> Result<String, serde_json::Error> {
    let request: RestoreRequest = serde_json::from_str(request_json)?;
    let manifest = &request.manifest;
    if manifest.get("format").and_then(Value::as_str) != Some(BACKUP_FORMAT)
        || manifest.get("version").and_then(Value::as_u64) != Some(BACKUP_VERSION)
    {
        return Err(serde::de::Error::custom("not a supported library backup"));
    }
    let mut books = Vec::new();
    let mut skipped = Vec::new();
    let mut positions = Map::new();
    for entry in manifest["books"].as_array().into_iter().flatten() {
        let id = entry.get("id").and_then(Value::as_str).unwrap_or_default();
        let reason = if !is_book_id(id) || archive_path(id, entry).is_none() {
            Some("invalid")
        } else if request.existing_book_ids.iter().any(|known| known == id) {
            Some("already-present")
        } else {
            None
        };
        if let Some(reason) = reason {
            skipped.push(serde_json::json!({"id": id, "reason": reason}));
            continue;
        }
        let path = archive_path(id, entry).unwrap_or_default();
        books.push(serde_json::json!({"id": id, "entry": entry, "archivePath": path}));
        if let Some(saved) = manifest["positions"].get(id).and_then(Value::as_object) {
            let kept: Map<String, Value> = saved
                .iter()
                .filter(|(key, _)| BACKUP_POSITION_KEYS.contains(&key.as_str()))
                .map(|(key, value)| (key.clone(), value.clone()))
                .collect();
            if !kept.is_empty() {
                positions.insert(id.to_string(), Value::Object(kept));
            }
        }
    }
    let settings: Map<String, Value> = manifest["settings"]
        .as_object()
        .into_iter()
        .flatten()
        .filter(|(key, _)| {
            BACKUP_SETTING_KEYS.contains(&key.as_str())
                && !request.existing_setting_keys.iter().any(|set| set == *key)
        })
        .map(|(key, value)| (key.clone(), value.clone()))
        .collect();
    serde_json::to_string(&serde_json::json!({
        "books": books,
        "skipped": skipped,
        "positions": positions,
        "settings": settings,
    }))
}
