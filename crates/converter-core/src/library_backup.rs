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
