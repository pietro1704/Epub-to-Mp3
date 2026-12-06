//! The library's "Recently read or played" order, shared by every client.
//!
//! A book's recency is the latest of when it was added, last opened (to read or to listen)
//! and last heard. A book just added therefore comes first until another book is opened or
//! played. Ties keep the newest added first, then the given order.
//!
//! Adding a book that is already in the library moves it to the top by updating its
//! `addedAt` only. It was not read, so it gets no read date: a book's "Read {date}" is the
//! latest of opened and played, and only books opened or played have one.
use std::collections::BTreeMap;

use serde::{Deserialize, Serialize};

/// What the order reads of one library entry. Times are milliseconds since the Unix epoch.
#[derive(Debug, Clone, PartialEq, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LibraryEntry {
    pub id: String,
    pub added_at: f64,
    #[serde(default)]
    pub last_opened_at: Option<f64>,
    #[serde(default)]
    pub last_played_at: Option<f64>,
}

impl LibraryEntry {
    /// The latest of added, opened and played.
    pub fn recency_at(&self) -> f64 {
        self.last_read_at()
            .map_or(self.added_at, |read| read.max(self.added_at))
    }

    /// The latest of opened and played: the book's read date. None when it was never opened
    /// or played, even if it was added again later.
    pub fn last_read_at(&self) -> Option<f64> {
        [self.last_opened_at, self.last_played_at]
            .into_iter()
            .flatten()
            .reduce(f64::max)
    }
}

/// Entry ids, most recent first.
pub fn recent_order(entries: &[LibraryEntry]) -> Vec<String> {
    let mut sorted: Vec<&LibraryEntry> = entries.iter().collect();
    sorted.sort_by(|left, right| {
        right
            .recency_at()
            .total_cmp(&left.recency_at())
            .then(right.added_at.total_cmp(&left.added_at))
    });
    sorted.into_iter().map(|entry| entry.id.clone()).collect()
}

#[derive(Deserialize)]
struct Request {
    books: Vec<LibraryEntry>,
}

#[derive(Serialize)]
#[serde(rename_all = "camelCase")]
struct Response {
    ids: Vec<String>,
    /// Whole milliseconds, only for books opened or played.
    last_read_at: BTreeMap<String, i64>,
}

/// `{books: [{id, addedAt, lastOpenedAt?, lastPlayedAt?}]}` in,
/// `{ids: [...], lastReadAt: {id: millis}}` out.
pub fn recent_order_json(request_json: &str) -> Result<String, serde_json::Error> {
    let request: Request = serde_json::from_str(request_json)?;
    let last_read_at = request
        .books
        .iter()
        .filter_map(|entry| Some((entry.id.clone(), entry.last_read_at()?.round() as i64)))
        .collect();
    serde_json::to_string(&Response {
        ids: recent_order(&request.books),
        last_read_at,
    })
}

#[cfg(test)]
mod tests {
    use super::*;

    fn entry(id: &str, added: f64, opened: Option<f64>, played: Option<f64>) -> LibraryEntry {
        LibraryEntry {
            id: id.into(),
            added_at: added,
            last_opened_at: opened,
            last_played_at: played,
        }
    }

    #[test]
    fn a_book_just_added_comes_before_books_read_or_played_earlier() {
        let read = entry("read", 100.0, Some(500.0), None);
        let played = entry("played", 200.0, Some(300.0), Some(700.0));
        let added = entry("added", 900.0, None, None);
        assert_eq!(
            recent_order(&[read, played, added]),
            ["added", "played", "read"]
        );
    }

    #[test]
    fn opening_or_playing_after_the_addition_moves_that_book_ahead() {
        let added = entry("added", 900.0, None, None);
        let opened = entry("opened", 100.0, Some(950.0), None);
        let played = entry("played", 50.0, None, Some(920.0));
        let older = entry("older", 10.0, None, None);
        assert_eq!(
            recent_order(&[older, added, played, opened]),
            ["opened", "played", "added", "older"]
        );
    }

    #[test]
    fn equal_recency_keeps_the_newest_added_first_then_the_given_order() {
        let first = entry("first", 100.0, Some(500.0), None);
        let second = entry("second", 200.0, Some(500.0), None);
        let third = entry("third", 200.0, None, Some(500.0));
        assert_eq!(
            recent_order(&[first, second, third]),
            ["second", "third", "first"]
        );
    }

    #[test]
    fn a_re_added_never_opened_book_comes_first_without_a_read_date() {
        // Adding a book again bumps only addedAt; it was never opened or played.
        let output = recent_order_json(
            r#"{"books":[{"id":"read","addedAt":100,"lastOpenedAt":500},{"id":"readded","addedAt":900}]}"#,
        )
        .unwrap();
        assert_eq!(
            output,
            r#"{"ids":["readded","read"],"lastReadAt":{"read":500}}"#
        );
    }
    #[test]
    fn json_round_trip_accepts_missing_times() {
        let output = recent_order_json(
            r#"{"books":[{"id":"a","addedAt":1,"lastOpenedAt":5},{"id":"b","addedAt":9}]}"#,
        )
        .unwrap();
        assert_eq!(output, r#"{"ids":["b","a"],"lastReadAt":{"a":5}}"#);
    }
}
