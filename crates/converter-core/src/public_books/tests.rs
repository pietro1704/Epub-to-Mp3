use std::cell::Cell;

use serde_json::{json, Value};
use url::Url;

use super::search_json;

const CATALOG: &[u8] = include_bytes!("../../tests/fixtures/pg_catalog.csv.gz");

fn served(_: &Url) -> Result<Vec<u8>, String> {
    Ok(CATALOG.to_vec())
}

fn down(_: &Url) -> Result<Vec<u8>, String> {
    Err("timed out".into())
}

fn ask(
    cache: &tempfile::TempDir,
    query: &str,
    language: &str,
    page: usize,
    fetch: &dyn Fn(&Url) -> Result<Vec<u8>, String>,
) -> Value {
    let request = json!({
        "query": query, "language": language, "page": page,
        "cacheDir": cache.path(),
    });
    serde_json::from_str(&search_json(&request.to_string(), fetch).unwrap()).unwrap()
}

fn ids(reply: &Value) -> Vec<u64> {
    reply["books"]
        .as_array()
        .unwrap()
        .iter()
        .map(|book| book["id"].as_u64().unwrap())
        .collect()
}

#[test]
fn finds_portuguese_and_english_books_in_the_official_catalog() {
    let cache = tempfile::tempdir().unwrap();
    let pt = ask(&cache, "dom casmurro", "pt", 1, &served);
    assert_eq!(pt["state"], "results");
    assert_eq!(ids(&pt), [4828, 28739, 55752]);
    let book = &pt["books"][2];
    assert_eq!(book["authors"], json!(["Machado de Assis"]));
    assert_eq!(
        book["files"][0]["url"],
        "https://www.gutenberg.org/ebooks/55752.epub3.images"
    );
    let en = ask(&cache, "TWAIN, mark", "en", 1, &served);
    assert_eq!(ids(&en), [74, 76]);
    assert_eq!(
        en["books"][0]["title"],
        "The Adventures of Tom Sawyer, Complete"
    );
    assert_eq!(en["books"][0]["authors"], json!(["Twain, Mark"]));
    assert_eq!(
        ids(&ask(&cache, "papéis", "en", 1, &served)),
        [] as [u64; 0]
    );
    assert_eq!(ids(&ask(&cache, "misérables", "fr", 1, &served)), [17489]);
    assert_eq!(ids(&ask(&cache, "miserables", "all", 1, &served)), [17489]);
}

#[test]
fn every_outcome_is_a_final_state() {
    let cache = tempfile::tempdir().unwrap();
    assert_eq!(ask(&cache, "zzzz", "all", 1, &served)["state"], "noResults");
    assert_eq!(ask(&cache, "  ", "all", 1, &down)["state"], "noResults");
    let empty = tempfile::tempdir().unwrap();
    assert_eq!(ask(&empty, "zzzz", "all", 1, &down)["state"], "failed");
    let fallback = ask(&empty, "papeis", "pt", 1, &down);
    assert_eq!(fallback["state"], "catalogUnavailable");
    assert_eq!(ids(&fallback), [57001]);
    assert_eq!(ask(&empty, "papeis", "pt", 2, &down)["state"], "failed");
}

#[test]
fn downloads_the_catalog_once_and_keeps_it_when_a_refresh_fails() {
    let cache = tempfile::tempdir().unwrap();
    let calls = Cell::new(0);
    let counting = |url: &Url| {
        calls.set(calls.get() + 1);
        served(url)
    };
    ask(&cache, "twain", "all", 1, &counting);
    ask(&cache, "twain", "all", 1, &counting);
    assert_eq!(calls.get(), 1);
    let file = std::fs::File::options()
        .write(true)
        .open(cache.path().join("pg_catalog.csv.gz"))
        .unwrap();
    file.set_modified(std::time::SystemTime::UNIX_EPOCH)
        .unwrap();
    assert_eq!(ids(&ask(&cache, "twain", "all", 1, &down)), [74, 76]);
    let garbage = |_: &Url| Ok(b"<html>503</html>".to_vec());
    assert_eq!(ids(&ask(&cache, "twain", "all", 1, &garbage)), [74, 76]);
}

#[test]
fn pages_through_a_long_answer() {
    let mut csv = String::from("Text#,Type,Issued,Title,Language,Authors,Subjects\n");
    for id in 1..=40 {
        csv.push_str(&format!("{id},Text,2000-01-01,Tale {id},en,Nobody,x\n"));
    }
    let mut gzip = flate2::write::GzEncoder::new(Vec::new(), flate2::Compression::fast());
    std::io::Write::write_all(&mut gzip, csv.as_bytes()).unwrap();
    let bytes = gzip.finish().unwrap();
    let fetch = move |_: &Url| Ok(bytes.clone());
    let cache = tempfile::tempdir().unwrap();
    let first = ask(&cache, "tale", "all", 1, &fetch);
    assert_eq!(
        (ids(&first).len(), first["hasMore"].clone()),
        (32, json!(true))
    );
    let second = ask(&cache, "tale", "all", 2, &fetch);
    assert_eq!(
        (ids(&second).len(), second["hasMore"].clone()),
        (8, json!(false))
    );
}

/// PUBLIC-SEARCH-OLD-SPELLING: the catalog keeps the spelling of the printed edition
/// ("Memorias Posthumas de Braz Cubas"), and readers type today's.
#[test]
fn todays_spelling_finds_a_title_printed_in_the_old_one() {
    let csv = "Text#,Type,Issued,Title,Language,Authors,Subjects\n\
        54829,Text,2017-06-01,Memorias Posthumas de Braz Cubas,pt,\"Machado de Assis, 1839-1908\",x\n\
        3333,Text,2002-01-01,Os Lusiadas,pt,\"Camões, Luís de, 1524?-1580\",x\n\
        28127,Text,2009-02-01,A Pharmacia do Egypto,pt,Nobody,x\n\
        112,Text,2000-01-01,Tale 112,en,Nobody,x\n";
    let mut gzip = flate2::write::GzEncoder::new(Vec::new(), flate2::Compression::fast());
    std::io::Write::write_all(&mut gzip, csv.as_bytes()).unwrap();
    let bytes = gzip.finish().unwrap();
    let fetch = move |_: &Url| Ok(bytes.clone());
    let cache = tempfile::tempdir().unwrap();
    let found = |query: &str| ids(&ask(&cache, query, "all", 1, &fetch));
    assert_eq!(found("memórias póstumas de brás cubas"), [54829]);
    assert_eq!(found("memorias postumas"), [54829]);
    assert_eq!(found("Braz Cubas"), [54829]);
    assert_eq!(found("farmácia"), [28127]);
    assert_eq!(found("lusíadas"), [3333]);
    // Doubled digits are a different number, not a spelling.
    assert_eq!(found("tale 112"), [112]);
    assert_eq!(found("tale 1112"), [] as [u64; 0]);
}

/// Real network: `cargo test -p converter-core public_books -- --ignored`.
#[test]
#[ignore = "reaches www.gutenberg.org"]
fn live_search_and_download_in_portuguese_and_english() {
    let cache = tempfile::tempdir().unwrap();
    for (query, language) in [
        ("machado de assis", "pt"),
        ("mark twain", "en"),
        ("victor hugo", "fr"),
        ("goethe", "de"),
        ("cervantes", "es"),
    ] {
        let request = json!({"query": query, "language": language, "cacheDir": cache.path()});
        let reply: Value =
            serde_json::from_str(&super::public_books_json(&request.to_string()).unwrap()).unwrap();
        assert_eq!(reply["state"], "results", "{query}");
        let book = reply["books"]
            .as_array()
            .unwrap()
            .iter()
            .find(|book| book["provider"] == "gutenberg")
            .unwrap();
        let url = Url::parse(book["files"][0]["url"].as_str().unwrap()).unwrap();
        let epub = super::fetch::get(&url).unwrap();
        crate::epub_download_check::check_download_epub(std::io::Cursor::new(&epub)).unwrap();
        println!(
            "{query}: {} books, downloaded {} ({} bytes)",
            reply["books"].as_array().unwrap().len(),
            book["title"],
            epub.len()
        );
    }
}
