//! Recorded answers for "Kenobi John Jackson Miller"; Google's is written to its documented
//! shape because the keyless quota was exhausted when the others were recorded.
use super::*;
use serde_json::{json, Value};
use std::io::Write;

const DIRTY_TITLE: &str = "Kenobi_Star_Wars_Legends_John_Jackso_z_library";

fn recorded(url: &Url) -> Result<Vec<u8>, FetchError> {
    Ok(match url.host_str() {
        Some("openlibrary.org") => include_bytes!("fixtures/open_library.json").to_vec(),
        Some("itunes.apple.com") => include_bytes!("fixtures/itunes.json").to_vec(),
        _ => include_bytes!("fixtures/google_books.json").to_vec(),
    })
}

fn call(request: Value, get: impl FnMut(&Url, u64) -> Result<Vec<u8>, FetchError>) -> Value {
    serde_json::from_str(&answer(&request.to_string(), get).unwrap()).unwrap()
}

fn offline(_: &Url, _: u64) -> Result<Vec<u8>, FetchError> {
    Err(FetchError::Offline)
}

fn found(source: &str) -> Vec<Value> {
    let reply = call(
        json!({"action": "search", "source": source, "query": "Kenobi John Jackson Miller"}),
        |url, _| recorded(url),
    );
    assert_eq!(reply["error"], Value::Null);
    reply["candidates"].as_array().unwrap().clone()
}

fn png(width: u32, height: u32) -> Vec<u8> {
    let mut bytes = std::io::Cursor::new(Vec::new());
    image::DynamicImage::new_rgb8(width, height)
        .write_to(&mut bytes, image::ImageFormat::Png)
        .unwrap();
    bytes.into_inner()
}

#[test]
fn a_dirty_file_name_becomes_a_readable_query() {
    let reply = call(
        json!({"action": "plan", "title": DIRTY_TITLE, "author": "Unknown"}),
        offline,
    );
    assert_eq!(reply["query"], "Kenobi Star Wars Legends John Jackso");
    assert_eq!(reply["sources"].as_array().unwrap().len(), 4);
    let reply = call(
        json!({"action": "plan", "title": " ", "author": null,
               "fileName": "Dune (Frank Herbert) (Z-Library).epub"}),
        offline,
    );
    assert_eq!(reply["query"], "Dune");
    let reply = call(
        json!({"action": "plan", "title": "Kenobi", "author": "John Jackson Miller"}),
        offline,
    );
    assert_eq!(reply["query"], "Kenobi John Jackson Miller");
}

#[test]
fn a_source_with_no_result_is_asked_again_with_a_shorter_query() {
    let mut asked = Vec::new();
    call(
        json!({"action": "search", "source": "openLibrary",
               "query": "Kenobi Star Wars Legends John Jackso"}),
        |url, _| {
            asked.push(url.query_pairs().next().unwrap().1.into_owned());
            Ok(br#"{"docs": []}"#.to_vec())
        },
    );
    assert_eq!(
        asked,
        [
            "Kenobi Star Wars Legends John Jackso",
            "Kenobi Star Wars Legends",
            "Kenobi Star Wars"
        ]
    );
}

#[test]
fn every_source_yields_https_covers() {
    for source in ["openLibrary", "googleBooks", "itunes"] {
        let candidates = found(source);
        assert!(!candidates.is_empty(), "{source}");
        for candidate in candidates {
            for key in ["thumbnail", "image"] {
                let url = Url::parse(candidate[key].as_str().unwrap()).unwrap();
                assert!(fetch::is_allowed(&url), "{url}");
            }
        }
    }
    assert_eq!(found("googleBooks").len(), 1);
}

#[test]
fn the_recommended_kenobi_cover_is_apples_and_a_pick_stays_selected() {
    let candidates: Vec<Value> = ["openLibrary", "googleBooks", "itunes"]
        .iter()
        .flat_map(|source| found(source))
        .collect();
    let reply = call(
        json!({"action": "rank", "query": "Kenobi Star Wars Legends John Jackso",
               "candidates": candidates}),
        offline,
    );
    let first = &reply["candidates"][0];
    assert_eq!(reply["recommended"], first["id"]);
    assert_eq!(reply["selected"], first["id"]);
    assert_eq!(first["source"], "itunes");
    assert!(first["title"].as_str().unwrap().contains("Kenobi"));
    let last = reply["candidates"].as_array().unwrap().last().unwrap()["id"].clone();
    let again = call(
        json!({"action": "rank", "query": "Kenobi", "candidates": candidates, "picked": last}),
        offline,
    );
    assert_eq!(again["selected"], last);
}

#[test]
fn one_offline_or_broken_source_does_not_fail_the_request() {
    let request = json!({"action": "search", "source": "itunes", "query": "Kenobi"});
    assert_eq!(call(request.clone(), offline)["error"], "offline");
    let broken = call(request, |_, _| Ok(b"<html>".to_vec()));
    assert_eq!(broken["error"], "failed");
}

#[test]
fn only_https_on_known_hosts_is_requested() {
    for refused in [
        "http://covers.openlibrary.org/b/id/1-L.jpg",
        "https://example.com/cover.jpg",
        "https://archive.org.example.com/a.jpg",
        "https://user@itunes.apple.com/a",
        "file:///etc/passwd",
    ] {
        let reply = call(json!({"action": "image", "url": refused}), |_, _| {
            panic!("requested {refused}")
        });
        assert_eq!(reply["error"], "invalid", "{refused}");
    }
}

#[test]
fn downloaded_pictures_are_checked_and_bounded() {
    let request = json!({"action": "image", "maxEdge": 300,
                         "url": "https://covers.openlibrary.org/b/id/1-L.jpg"});
    let reply = call(request.clone(), |_, _| Ok(png(400, 600)));
    assert_eq!(
        (reply["width"].as_u64(), reply["height"].as_u64()),
        (Some(200), Some(300))
    );
    for bytes in [b"<svg/>".to_vec(), png(1, 1)] {
        let reply = call(request.clone(), |_, _| Ok(bytes.clone()));
        assert_eq!(reply["error"], "invalid");
    }
}

#[test]
fn covers_inside_the_book_and_from_a_file_are_offered() {
    let directory = tempfile::tempdir().unwrap();
    let book = directory.path().join("book.epub");
    let mut zip = zip::ZipWriter::new(std::fs::File::create(&book).unwrap());
    for (name, bytes) in [
        ("OEBPS/images/figure.png", png(80, 60)),
        ("OEBPS/images/plate.png", png(600, 900)),
        ("OEBPS/images/cover.png", png(400, 600)),
    ] {
        zip.start_file(name, zip::write::SimpleFileOptions::default())
            .unwrap();
        zip.write_all(&bytes).unwrap();
    }
    zip.finish().unwrap();
    let reply = call(
        json!({"action": "search", "source": "book", "query": "", "bookPath": book}),
        offline,
    );
    let ids: Vec<_> = reply["candidates"]
        .as_array()
        .unwrap()
        .iter()
        .map(|c| c["id"].clone())
        .collect();
    assert_eq!(
        ids,
        ["book:OEBPS/images/cover.png", "book:OEBPS/images/plate.png"]
    );
    let inside = call(
        json!({"action": "image", "url": ids[0], "bookPath": book}),
        offline,
    );
    assert_eq!(inside["width"], 400);
    let file = directory.path().join("mine.png");
    std::fs::write(&file, png(100, 150)).unwrap();
    assert_eq!(
        call(json!({"action": "image", "path": file}), offline)["height"],
        150
    );
}
