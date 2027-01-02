//! The search over answers recorded from pt.wikisource.org on 2027-01-02.
use url::Url;

use super::tests::{ask, ids, served};

const CASMURRO: &str = include_str!("../../tests/fixtures/wikisource/titles_casmurro.json");

/// WIKISOURCE-EMPTY-EXPORT: `Dom Casmurro (1899)` shows the pages of a scan that was replaced,
/// so it has no text and exports an empty book.
#[test]
fn a_page_without_text_is_not_offered() {
    let cache = tempfile::tempdir().unwrap();
    let fetch = |url: &Url| match url.host_str() {
        Some("pt.wikisource.org") => Ok(CASMURRO.as_bytes().to_vec()),
        _ => served(url),
    };
    let reply = ask(&cache, "casmurro", "pt", 1, &fetch);
    assert_eq!(ids(&reply), [4828, 28739, 5030, 55752]);
}
