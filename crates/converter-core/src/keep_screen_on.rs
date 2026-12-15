//! The "Keep screen on" reader setting (card KEEP-SCREEN-ON-SETTING-20261214).
//!
//! Off by default (Pietro). When on, the screen must not dim while a book is open in the reader
//! and the app is in the foreground; it returns to normal when the reader closes or the app goes
//! to the background. Each client stores the toggle in its own preferences and asks [`should_hold`]
//! whenever the toggle, the reader or the app lifecycle changes, then holds or releases its
//! platform lock (Android/Linux/Windows wakelock, web Screen Wake Lock).
use serde::Deserialize;

/// The setting before the user chose: off.
pub const DEFAULT_ENABLED: bool = false;

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct HoldRequest {
    #[serde(default)]
    pub enabled: bool,
    #[serde(default)]
    pub reader_open: bool,
    #[serde(default)]
    pub foreground: bool,
}

/// Whether the screen must be held awake right now.
pub fn should_hold(request: &HoldRequest) -> bool {
    request.enabled && request.reader_open && request.foreground
}

/// `{defaultEnabled}`: the setting before the user chose, for the clients' settings screens.
pub fn options_json() -> String {
    serde_json::json!({ "defaultEnabled": DEFAULT_ENABLED }).to_string()
}

/// [`HoldRequest`] JSON in, `{hold}` JSON out.
pub fn should_hold_json(request_json: &str) -> Result<String, serde_json::Error> {
    let request: HoldRequest = serde_json::from_str(request_json)?;
    Ok(serde_json::json!({ "hold": should_hold(&request) }).to_string())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn hold(enabled: bool, reader_open: bool, foreground: bool) -> bool {
        should_hold(&HoldRequest {
            enabled,
            reader_open,
            foreground,
        })
    }

    #[test]
    fn the_screen_is_held_only_with_the_setting_on_in_an_open_reader_in_the_foreground() {
        assert!(hold(true, true, true));
        assert!(!hold(false, true, true));
        assert!(!hold(true, false, true));
        assert!(!hold(true, true, false));
    }

    #[test]
    fn the_setting_is_off_before_the_user_chooses() {
        assert!(!DEFAULT_ENABLED);
        assert_eq!(options_json(), r#"{"defaultEnabled":false}"#);
    }

    #[test]
    fn json_missing_fields_never_hold_the_screen() {
        assert_eq!(should_hold_json("{}").unwrap(), r#"{"hold":false}"#);
        assert_eq!(
            should_hold_json(r#"{"enabled":true,"readerOpen":true,"foreground":true}"#).unwrap(),
            r#"{"hold":true}"#
        );
        assert!(should_hold_json("nope").is_err());
    }
}
