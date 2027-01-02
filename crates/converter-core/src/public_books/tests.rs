use std::cell::Cell;

use serde_json::{json, Value};
use url::Url;

use super::search_json;

const CATALOG: &[u8] = include_bytes!("../../tests/fixtures/pg_catalog.csv.gz");

pub(super) fn served(_: &Url) -> Result<Vec<u8>, String> {
    Ok(CATALOG.to_vec())
}

fn down(_: &Url) -> Result<Vec<u8>, String> {
    Err("timed out".into())
}

pub(super) fn ask(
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

pub(super) fn ids(reply: &Value) -> Vec<u64> {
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
        if url.host_str() == Some("www.gutenberg.org") {
            calls.set(calls.get() + 1);
        }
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

/// What pt.wikisource.org answers: pages in id order with their rank in `index`.
const WIKISOURCE: &str = r#"{"batchcomplete":true,"query":{"pages":[
    {"pageid":5030,"ns":0,"title":"Dom Casmurro","index":2},
    {"pageid":5030,"ns":0,"title":"Dom Casmurro","index":5},
    {"pageid":5772,"ns":0,"title":"Dom Casmurro/I","index":1},
    {"pageid":13264,"ns":0,"title":"Casmurro","index":4,"pageprops":{"disambiguation":""}},
    {"pageid":220936,"ns":0,"title":"Dom Casmurro (1899)","index":3}]}}"#;

/// Answers the catalog, and `answer` for Wikisource.
fn with_wikisource(
    answer: Result<&'static str, &'static str>,
) -> impl Fn(&Url) -> Result<Vec<u8>, String> {
    move |url| match url.host_str() {
        Some("pt.wikisource.org") => answer
            .map(|body| body.as_bytes().to_vec())
            .map_err(str::to_owned),
        _ => served(url),
    }
}

#[test]
fn wikisource_works_come_between_the_curated_editions_and_the_catalog() {
    let cache = tempfile::tempdir().unwrap();
    for language in ["pt", "all"] {
        let reply = ask(
            &cache,
            "dom casmurro",
            language,
            1,
            &with_wikisource(Ok(WIKISOURCE)),
        );
        assert_eq!(reply["state"], "results");
        // No chapter, no list of other pages, and each work once.
        assert_eq!(
            ids(&reply),
            [4828, 28739, 5030, 220936, 55752],
            "{language}"
        );
        assert_eq!(
            reply["books"][3],
            json!({
                "provider": "wikisource", "id": 220936, "title": "Dom Casmurro (1899)",
                "authors": [], "languages": ["pt"],
                "files": [{
                    "format": "epub",
                    "url": "https://ws-export.wmcloud.org/?format=epub&lang=pt&page=Dom_Casmurro_%281899%29",
                }],
                "source": "https://pt.wikisource.org/wiki/Dom_Casmurro_(1899)",
            })
        );
    }
}

#[test]
fn a_wikisource_title_is_percent_encoded_in_both_addresses() {
    let cache = tempfile::tempdir().unwrap();
    let answer = r#"{"query":{"pages":[{"pageid":7,"title":"Quê? Brás & Cia","index":1}]}}"#;
    let reply = ask(&cache, "bras cia", "pt", 1, &with_wikisource(Ok(answer)));
    assert_eq!(
        reply["books"][0]["files"][0]["url"],
        "https://ws-export.wmcloud.org/?format=epub&lang=pt&page=Qu%C3%AA%3F_Br%C3%A1s_%26_Cia"
    );
    assert_eq!(
        reply["books"][0]["source"],
        "https://pt.wikisource.org/wiki/Qu%C3%AA%3F_Br%C3%A1s_&_Cia"
    );
}

#[test]
fn wikisource_is_asked_once_for_the_first_portuguese_page_only() {
    let cache = tempfile::tempdir().unwrap();
    let asked = std::cell::RefCell::new(Vec::new());
    let fetch = |url: &Url| {
        if url.host_str() == Some("pt.wikisource.org") {
            asked.borrow_mut().push(url.clone());
        }
        served(url)
    };
    ask(&cache, "casmurro", "en", 1, &fetch);
    ask(&cache, "casmurro", "fr", 1, &fetch);
    ask(&cache, "casmurro", "pt", 2, &fetch);
    ask(&cache, "casmurro", "all", 2, &fetch);
    ask(&cache, " - ", "pt", 1, &fetch);
    let request = json!({"query": "casmurro", "cacheDir": cache.path(), "catalogOnly": true});
    search_json(&request.to_string(), &fetch).unwrap();
    assert!(asked.borrow().is_empty());

    ask(&cache, "Brás -insource:/x/ \"Cubas\"", "pt", 1, &fetch);
    let asked = asked.borrow();
    assert_eq!(asked.len(), 1);
    let search = asked[0]
        .query_pairs()
        .find(|(name, _)| name == "gsrsearch")
        .unwrap()
        .1;
    // The reader's words only: what they typed never becomes a search operator.
    assert_eq!(
        search,
        r#"intitle:Brás intitle:insource intitle:x intitle:Cubas -incategory:"!Listas de versões" -intitle:/\//"#
    );
}

#[test]
fn a_failing_or_malformed_wikisource_keeps_the_other_results() {
    let cache = tempfile::tempdir().unwrap();
    for answer in [
        Err("timed out"),
        Ok("<html>503</html>"),
        Ok("{}"),
        Ok(r#"{"error":{"code":"ratelimited"}}"#),
        Ok(r#"{"query":{"pages":[{"title":1}]}}"#),
    ] {
        let reply = ask(&cache, "dom casmurro", "pt", 1, &with_wikisource(answer));
        assert_eq!(reply["state"], "results", "{answer:?}");
        assert_eq!(ids(&reply), [4828, 28739, 55752], "{answer:?}");
    }
}

#[test]
fn wikisource_answers_while_the_catalog_is_unavailable() {
    let cache = tempfile::tempdir().unwrap();
    let fetch = |url: &Url| match url.host_str() {
        Some("pt.wikisource.org") => Ok(WIKISOURCE.as_bytes().to_vec()),
        _ => down(url),
    };
    let reply = ask(&cache, "casmurro 1899", "pt", 1, &fetch);
    assert_eq!(reply["state"], "catalogUnavailable");
    assert_eq!(ids(&reply), [5030, 220936]);
}

#[test]
fn only_the_search_hosts_are_fetched_over_https() {
    for address in [
        "http://pt.wikisource.org/w/api.php",
        "https://en.wikisource.org/w/api.php",
        "https://ws-export.wmcloud.org/",
        "https://pt.wikisource.org.example.com/",
    ] {
        let refused = super::fetch::get(&Url::parse(address).unwrap());
        assert_eq!(refused, Err("address refused".into()), "{address}");
    }
}

/// Real network: `cargo test -p converter-core public_books -- --ignored`.
#[test]
#[ignore = "reaches pt.wikisource.org"]
fn live_wikisource_search_and_download() {
    static EXPORT: super::fetch::Limits = super::fetch::Limits {
        host: "ws-export.wmcloud.org",
        timeout: std::time::Duration::from_secs(120),
        max_bytes: 100 * 1024 * 1024,
    };
    for query in ["memórias póstumas", "lusíadas", "iracema"] {
        let started = std::time::Instant::now();
        let books = super::wikisource::books(query, &super::fetch::get);
        let searched = started.elapsed();
        let book = books.first().expect(query);
        let epub =
            super::fetch::get_within(&Url::parse(&book.files[0].url).unwrap(), &EXPORT).unwrap();
        crate::epub_download_check::check_download_epub(std::io::Cursor::new(&epub)).unwrap();
        let titles: Vec<_> = books.iter().map(|book| &book.title).collect();
        assert!(epub.len() > 100_000, "{query}: an export without the text");
        println!(
            "{query}: {titles:?} in {searched:?}, downloaded {} ({} bytes)",
            book.source,
            epub.len()
        );
    }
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
