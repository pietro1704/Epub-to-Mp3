//! One bounded, rotating on-device log shared by every client (card DEVICE-LOGS-BOUNDED-20261214).
//!
//! When a bug is reported, an agent pulls this log from the device and sees what happened. Each
//! line is one JSON object `{t, client, component, event, fields}`. The log never exceeds
//! [`MAX_FILES`] files of [`MAX_FILE_BYTES`] each, in an app-private directory the client passes
//! in. Book text and secrets must not be logged: values under sensitive keys are redacted,
//! absolute paths shrink to their file name and long strings are cut.
use std::fs::{self, File, OpenOptions};
use std::io::{self, Write};
use std::path::{Path, PathBuf};
use std::time::{SystemTime, UNIX_EPOCH};

use serde_json::{json, Map, Value};

/// Size cap of one log file.
pub const MAX_FILE_BYTES: u64 = 2 * 1024 * 1024;
/// Files kept: `device.log` (newest) and `device.log.1` .. `device.log.{MAX_FILES - 1}`.
pub const MAX_FILES: usize = 5;
pub const FILE_NAME: &str = "device.log";
/// Longest string value kept in a line.
pub const MAX_VALUE_CHARS: usize = 512;
/// Longest line written; a longer event is replaced by a truncation marker.
pub const MAX_LINE_BYTES: usize = 4096;

const SENSITIVE_KEYS: [&str; 8] = [
    "text",
    "token",
    "key",
    "password",
    "secret",
    "authorization",
    "cookie",
    "body",
];

static GLOBAL: std::sync::Mutex<Option<DeviceLog>> = std::sync::Mutex::new(None);

/// Makes `log` the process-wide device log that [`record`] and the native boundary write to.
pub fn install(log: DeviceLog) {
    *GLOBAL
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner()) = Some(log);
}

/// Runs `action` on the installed log; `None` when no client opened one.
pub fn with_installed<R>(
    action: impl FnOnce(&mut DeviceLog) -> io::Result<R>,
) -> Option<io::Result<R>> {
    let mut guard = GLOBAL
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner());
    guard.as_mut().map(action)
}

/// Best-effort event from inside core (a failed Piper segment, say); a missing log or a write
/// error is ignored because logging must never change what the work does.
pub fn record(component: &str, event: &str, fields: &Value) {
    let _ = with_installed(|log| log.append(component, event, fields));
}

pub struct DeviceLog {
    dir: PathBuf,
    client: String,
    file: File,
    size: u64,
}

impl DeviceLog {
    /// Opens (creating the directory) the log of `client` (`ios`, `android`, ...) in `dir`.
    pub fn open(dir: &Path, client: &str) -> io::Result<Self> {
        fs::create_dir_all(dir)?;
        let path = dir.join(FILE_NAME);
        let file = OpenOptions::new().create(true).append(true).open(&path)?;
        let size = file.metadata()?.len();
        Ok(Self {
            dir: dir.to_path_buf(),
            client: client.to_string(),
            file,
            size,
        })
    }

    pub fn path(&self) -> PathBuf {
        self.dir.join(FILE_NAME)
    }

    /// Appends one event, rotating first when the file would pass [`MAX_FILE_BYTES`].
    pub fn append(&mut self, component: &str, event: &str, fields: &Value) -> io::Result<()> {
        let millis = SystemTime::now()
            .duration_since(UNIX_EPOCH)
            .map_or(0, |d| d.as_millis());
        self.append_at(millis as u64, component, event, fields)
    }

    fn append_at(
        &mut self,
        millis: u64,
        component: &str,
        event: &str,
        fields: &Value,
    ) -> io::Result<()> {
        let mut line = json!({
            "t": millis, "client": self.client, "component": component,
            "event": event, "fields": sanitize(fields),
        })
        .to_string();
        if line.len() > MAX_LINE_BYTES {
            line = json!({"t": millis, "client": self.client, "component": component,
                "event": event, "fields": {"truncated": true}})
            .to_string();
        }
        line.push('\n');
        if self.size + line.len() as u64 > MAX_FILE_BYTES {
            self.rotate()?;
        }
        self.file.write_all(line.as_bytes())?;
        self.size += line.len() as u64;
        Ok(())
    }

    pub fn flush(&mut self) -> io::Result<()> {
        self.file.flush()?;
        self.file.sync_data()
    }

    fn rotate(&mut self) -> io::Result<()> {
        self.file.flush()?;
        let numbered = |n: usize| self.dir.join(format!("{FILE_NAME}.{n}"));
        let _ = fs::remove_file(numbered(MAX_FILES - 1));
        for n in (1..MAX_FILES - 1).rev() {
            if numbered(n).exists() {
                fs::rename(numbered(n), numbered(n + 1))?;
            }
        }
        fs::rename(self.path(), numbered(1))?;
        self.file = OpenOptions::new()
            .create(true)
            .append(true)
            .open(self.path())?;
        self.size = 0;
        Ok(())
    }
}

fn sanitize(value: &Value) -> Value {
    match value {
        Value::Object(map) => Value::Object(
            map.iter()
                .map(|(key, inner)| {
                    let lower = key.to_lowercase();
                    let sensitive = SENSITIVE_KEYS.iter().any(|word| lower.contains(word));
                    let clean = if sensitive {
                        json!("[redacted]")
                    } else {
                        sanitize(inner)
                    };
                    (key.clone(), clean)
                })
                .collect::<Map<_, _>>(),
        ),
        Value::Array(items) => Value::Array(items.iter().take(32).map(sanitize).collect()),
        Value::String(text) => Value::String(clean_string(text)),
        other => other.clone(),
    }
}

fn clean_string(text: &str) -> String {
    let looks_like_path = text.starts_with('/') || text.get(1..3) == Some(":\\");
    let base = if looks_like_path {
        text.rsplit(['/', '\\']).next().unwrap_or(text)
    } else {
        text
    };
    base.chars().take(MAX_VALUE_CHARS).collect()
}

#[cfg(test)]
mod tests {
    use super::*;

    fn read_all(dir: &Path) -> Vec<String> {
        let mut names: Vec<_> = fs::read_dir(dir)
            .unwrap()
            .map(|e| e.unwrap().file_name().to_string_lossy().to_string())
            .collect();
        names.sort();
        names
    }

    #[test]
    fn a_line_is_one_json_object_with_the_documented_keys() {
        let dir = tempfile::tempdir().unwrap();
        let mut log = DeviceLog::open(dir.path(), "android").unwrap();
        log.append("reader", "page_turn", &json!({"page": 3}))
            .unwrap();
        log.flush().unwrap();
        let text = fs::read_to_string(log.path()).unwrap();
        let line: Value = serde_json::from_str(text.trim()).unwrap();
        assert_eq!(line["client"], "android");
        assert_eq!(line["component"], "reader");
        assert_eq!(line["event"], "page_turn");
        assert_eq!(line["fields"]["page"], 3);
        assert!(line["t"].as_u64().unwrap() > 0);
    }

    #[test]
    fn the_log_never_exceeds_the_file_count_or_the_file_size() {
        let dir = tempfile::tempdir().unwrap();
        let mut log = DeviceLog::open(dir.path(), "linux").unwrap();
        let filler = "x".repeat(MAX_VALUE_CHARS);
        let lines = (MAX_FILE_BYTES as usize / 600) * (MAX_FILES + 3);
        for n in 0..lines {
            log.append("playback", "tick", &json!({"n": n, "note": filler}))
                .unwrap();
        }
        log.flush().unwrap();
        let names = read_all(dir.path());
        assert_eq!(names.len(), MAX_FILES, "{names:?}");
        for name in names {
            assert!(fs::metadata(dir.path().join(name)).unwrap().len() <= MAX_FILE_BYTES);
        }
        // The newest line survives in the current file; the oldest rotated out.
        let current = fs::read_to_string(log.path()).unwrap();
        assert!(current.contains(&format!("\"n\":{}", lines - 1)));
    }

    #[test]
    fn reopening_continues_the_same_file_and_its_size() {
        let dir = tempfile::tempdir().unwrap();
        DeviceLog::open(dir.path(), "ios")
            .unwrap()
            .append("a", "b", &json!({}))
            .unwrap();
        let mut again = DeviceLog::open(dir.path(), "ios").unwrap();
        assert!(again.size > 0);
        again.append("a", "c", &json!({})).unwrap();
        assert_eq!(fs::read_to_string(again.path()).unwrap().lines().count(), 2);
    }

    #[test]
    fn secrets_book_text_paths_and_long_values_are_not_logged() {
        let dir = tempfile::tempdir().unwrap();
        let mut log = DeviceLog::open(dir.path(), "ios").unwrap();
        log.append(
            "conversion",
            "start",
            &json!({"chapterText": "Era uma vez", "apiToken": "abc", "file": "/var/mobile/App/book.epub",
                    "win": "C:\\Users\\p\\book.epub", "long": "y".repeat(5000), "chapter": 2}),
        )
        .unwrap();
        let text = fs::read_to_string(log.path()).unwrap();
        assert!(!text.contains("Era uma vez") && !text.contains("abc"));
        assert!(!text.contains("/var/mobile") && !text.contains("Users"));
        assert!(text.contains("book.epub") && text.contains("\"chapter\":2"));
        assert!(text.len() <= MAX_LINE_BYTES + 1);
    }

    #[test]
    fn an_oversized_event_becomes_a_truncation_marker() {
        let dir = tempfile::tempdir().unwrap();
        let mut log = DeviceLog::open(dir.path(), "ios").unwrap();
        let many: Vec<Value> = (0..32)
            .map(|_| json!("z".repeat(MAX_VALUE_CHARS)))
            .collect();
        log.append("c", "e", &json!({"list": many})).unwrap();
        let text = fs::read_to_string(log.path()).unwrap();
        assert!(text.contains("\"truncated\":true"));
        assert!(text.len() <= MAX_LINE_BYTES);
    }
}
