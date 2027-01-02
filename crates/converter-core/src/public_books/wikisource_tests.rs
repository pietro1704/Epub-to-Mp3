//! The search over answers recorded from pt.wikisource.org on 2027-01-02.
use serde_json::{json, Value};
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

const TITLES: &str = include_str!("../../tests/fixtures/wikisource/titles_machado_de_assis.json");
const WORKS: &str = include_str!("../../tests/fixtures/wikisource/works_by_machado_de_assis.json");

/// The site's answer to each of the two searches of an author's name.
fn author_search(url: &Url) -> Result<Vec<u8>, String> {
    if url.host_str() != Some("pt.wikisource.org") {
        return served(url);
    }
    let lists_works = url
        .query_pairs()
        .any(|(name, value)| name == "gsrsearch" && value.contains("linksto:"));
    Ok(if lists_works { WORKS } else { TITLES }.into())
}

fn wikisource_books(reply: &Value) -> Vec<(String, Value)> {
    reply["books"]
        .as_array()
        .unwrap()
        .iter()
        .filter(|book| book["provider"] == "wikisource")
        .map(|book| {
            (
                book["title"].as_str().unwrap().to_owned(),
                book["authors"].clone(),
            )
        })
        .collect()
}

/// WIKISOURCE-AUTHOR: the works of an author rarely have the name in their title.
#[test]
fn an_author_query_lists_the_works_of_that_author() {
    let cache = tempfile::tempdir().unwrap();
    let reply = ask(&cache, "machado de assis", "pt", 1, &author_search);
    let books = wikisource_books(&reply);
    for title in [
        "Dom Casmurro",
        "Memórias Póstumas de Brás Cubas",
        "Esaú e Jacó",
    ] {
        let work = books.iter().find(|(found, _)| found == title);
        assert_eq!(
            work,
            Some(&(title.to_owned(), json!(["Machado de Assis"]))),
            "{title}"
        );
    }
    // The page about the author is no book, and the novel he translated is Victor Hugo's.
    assert!(books.iter().all(|(title, _)| !title.starts_with("Autor:")));
    assert!(books
        .iter()
        .all(|(title, _)| title != "Os Trabalhadores do Mar"));
}

#[test]
fn a_title_result_names_its_author() {
    let cache = tempfile::tempdir().unwrap();
    let fetch = |url: &Url| match url.host_str() {
        Some("pt.wikisource.org") => Ok(CASMURRO.as_bytes().to_vec()),
        _ => served(url),
    };
    let reply = ask(&cache, "casmurro", "pt", 1, &fetch);
    assert_eq!(
        wikisource_books(&reply),
        [("Dom Casmurro".to_owned(), json!(["Machado de Assis"]))]
    );
}

#[test]
fn a_failed_list_of_works_keeps_the_titles_found() {
    let cache = tempfile::tempdir().unwrap();
    let asked = std::cell::Cell::new(0);
    let fetch = |url: &Url| {
        if url.host_str() == Some("pt.wikisource.org") {
            asked.set(asked.get() + 1);
            if asked.get() == 2 {
                return Err("timed out".into());
            }
        }
        author_search(url)
    };
    let reply = ask(&cache, "machado de assis", "pt", 1, &fetch);
    assert_eq!(asked.get(), 2);
    assert_eq!(
        wikisource_books(&reply)[0],
        (
            "Ressurreição (Machado de Assis)".to_owned(),
            json!(["Machado de Assis"])
        )
    );
}

#[test]
fn an_answer_without_pages_is_no_result() {
    let cache = tempfile::tempdir().unwrap();
    let fetch = |url: &Url| match url.host_str() {
        Some("pt.wikisource.org") => {
            Ok(br#"{"query":{"searchinfo":{"totalhits":0},"search":[]}}"#.to_vec())
        }
        _ => served(url),
    };
    let reply = ask(&cache, "zzzz", "pt", 1, &fetch);
    assert_eq!(reply["state"], "noResults");
}

#[test]
fn the_second_question_gets_only_the_time_the_first_left() {
    use std::time::Duration;
    let limits = super::fetch::Limits {
        host: "pt.wikisource.org",
        timeout: Duration::from_secs(10),
        max_bytes: 1,
    };
    let left = limits.after(Duration::from_secs(7)).unwrap();
    assert_eq!(left.timeout, Duration::from_secs(3));
    assert!(limits.after(Duration::from_secs(10)).is_err());
}

/// Real network: `cargo test -p converter-core public_books -- --ignored`.
#[test]
#[ignore = "reaches pt.wikisource.org"]
fn live_author_search() {
    for query in ["machado de assis", "camões", "eça de queiroz", "casmurro"] {
        let started = std::time::Instant::now();
        let books = super::wikisource::books(query, &super::fetch::for_one_search());
        println!("{query} in {:?}", started.elapsed());
        for book in &books {
            println!("  {} | {}", book.title, book.authors.join(", "));
        }
        assert!(books.iter().any(|book| !book.authors.is_empty()), "{query}");
        std::thread::sleep(std::time::Duration::from_secs(6));
    }
}
