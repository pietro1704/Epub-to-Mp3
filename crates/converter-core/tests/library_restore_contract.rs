use converter_core::library_backup::plan_library_restore_json;
use serde_json::{json, Value};

const A: &str = "aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa";
const B: &str = "bbbbbbbbbbbbbbbbbbbbbbbbbbbbbbbb";
const C: &str = "cccccccccccccccccccccccccccccccc";

fn plan(request: Value) -> Result<Value, serde_json::Error> {
    plan_library_restore_json(&request.to_string()).map(|r| serde_json::from_str(&r).unwrap())
}

fn manifest() -> Value {
    json!({
        "format": "epubtomp3-library-backup",
        "version": 1,
        "books": [
            {"id": A, "title": "A", "filePath": format!("books/{A}.epub")},
            {"id": B, "title": "B", "filePath": format!("books/{B}.pdf")},
            {"id": "../evil", "title": "X", "filePath": "books/../evil.epub"},
            {"id": C, "title": "C", "filePath": "elsewhere/c.epub"}
        ],
        "positions": {
            A: {"readingChapterIndex": 4, "listeningSeconds": 12.5, "bogus": 1},
            B: {"pdfPageNumber": 9}
        },
        "settings": {"readerTheme": "sepia", "wpm": 200, "credentials": "no"}
    })
}

#[test]
fn restores_missing_books_with_their_positions_and_keeps_local_ones() {
    let out =
        plan(json!({"manifest": manifest(), "existingBookIds": [B], "existingSettingKeys": []}))
            .unwrap();
    let ids: Vec<&str> = out["books"]
        .as_array()
        .unwrap()
        .iter()
        .map(|b| b["id"].as_str().unwrap())
        .collect();
    assert_eq!(ids, [A]);
    assert_eq!(out["books"][0]["archivePath"], format!("books/{A}.epub"));
    assert_eq!(out["positions"][A]["readingChapterIndex"], 4);
    assert_eq!(out["positions"][A]["listeningSeconds"], 12.5);
    assert!(out["positions"][A].get("bogus").is_none());
    assert!(out["positions"].get(B).is_none(), "local position wins");
    let skipped: Vec<(&str, &str)> = out["skipped"]
        .as_array()
        .unwrap()
        .iter()
        .map(|s| (s["id"].as_str().unwrap(), s["reason"].as_str().unwrap()))
        .collect();
    assert!(skipped.contains(&(B, "already-present")));
    assert!(skipped.contains(&("../evil", "invalid")));
    assert!(skipped.contains(&(C, "invalid")));
}

#[test]
fn restores_only_known_settings_that_are_not_set_locally() {
    let out = plan(
        json!({"manifest": manifest(), "existingBookIds": [], "existingSettingKeys": ["wpm"]}),
    )
    .unwrap();
    assert_eq!(out["settings"], json!({"readerTheme": "sepia"}));
}

#[test]
fn rejects_a_manifest_of_another_format_or_version() {
    let mut other = manifest();
    other["format"] = json!("something-else");
    assert!(
        plan(json!({"manifest": other, "existingBookIds": [], "existingSettingKeys": []})).is_err()
    );
    let mut newer = manifest();
    newer["version"] = json!(2);
    assert!(
        plan(json!({"manifest": newer, "existingBookIds": [], "existingSettingKeys": []})).is_err()
    );
}
