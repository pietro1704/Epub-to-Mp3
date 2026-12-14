//! Which book the player is playing (card PLAYING-BOOK-IDENTITY-IN-CORE-20261214).
//!
//! Every client used to keep its own "this book is the one playing" check, and one of them
//! highlighted the playing book inside another open book. The identity is one rule: the player
//! holds a book id, and a book is the playing one only when its own id is the same non-empty id.
//! A missing, blank or other id never matches, and ids compare as written (after trimming).
use serde::{Deserialize, Serialize};

#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct PlayingBookRequest {
    /// The book the player holds now; `None` when nothing is loaded.
    #[serde(default)]
    pub playing_book_id: Option<String>,
    /// The book the screen or row asks about.
    #[serde(default)]
    pub book_id: Option<String>,
}

#[derive(Debug, Clone, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct PlayingBookAnswer {
    pub is_playing: bool,
}

/// Whether [`book_id`] is the book the player is playing.
pub fn is_playing(playing_book_id: Option<&str>, book_id: Option<&str>) -> bool {
    fn id(value: Option<&str>) -> Option<&str> {
        value.map(str::trim).filter(|value| !value.is_empty())
    }
    match (id(playing_book_id), id(book_id)) {
        (Some(playing), Some(book)) => playing == book,
        _ => false,
    }
}

/// JSON form of [`is_playing`]: a [`PlayingBookRequest`] in, `{"isPlaying":bool}` out.
pub fn is_playing_json(request_json: &str) -> Result<String, serde_json::Error> {
    let request: PlayingBookRequest = serde_json::from_str(request_json)?;
    serde_json::to_string(&PlayingBookAnswer {
        is_playing: is_playing(
            request.playing_book_id.as_deref(),
            request.book_id.as_deref(),
        ),
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn only_the_book_the_player_holds_is_playing() {
        assert!(is_playing(Some("book-a"), Some("book-a")));
        assert!(!is_playing(Some("book-a"), Some("book-b")));
    }

    #[test]
    fn nothing_loaded_or_a_blank_id_never_matches() {
        assert!(!is_playing(None, Some("book-a")));
        assert!(!is_playing(Some("book-a"), None));
        assert!(!is_playing(Some(""), Some("")));
        assert!(!is_playing(Some("  "), Some("  ")));
        assert!(!is_playing(None, None));
    }

    #[test]
    fn json_answers_in_camel_case_and_rejects_bad_input() {
        assert_eq!(
            is_playing_json(r#"{"playingBookId":"a","bookId":"a"}"#).unwrap(),
            r#"{"isPlaying":true}"#
        );
        assert_eq!(
            is_playing_json(r#"{"playingBookId":"a","bookId":"b"}"#).unwrap(),
            r#"{"isPlaying":false}"#
        );
        assert!(is_playing_json("{").is_err());
    }
}
