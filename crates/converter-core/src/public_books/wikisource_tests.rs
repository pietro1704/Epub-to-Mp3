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
