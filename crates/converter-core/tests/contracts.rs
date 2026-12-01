//! Runs the shared contract cases in `tests/contracts`.
use converter_core::chapter_downloads::{ChapterDownloadEvent, ChapterDownloads};
use serde_json::{json, Value};

fn run(operation: &str, input: &Value) -> Value {
    match operation {
        "pdfReadingMap" => {
            let output = converter_core::pdf_reading_map_json(&input.to_string()).unwrap();
            serde_json::from_str(&output).unwrap()
        }
        "chapterDownloads" => {
            let mut board = ChapterDownloads::default();
            for event in input["events"].as_array().unwrap() {
                let event: ChapterDownloadEvent = serde_json::from_value(event.clone()).unwrap();
                board.apply(event);
            }
            json!({"chapters": board.chapters, "summary": board.summary()})
        }
        other => panic!("unknown contract operation {other}"),
    }
}

#[test]
fn every_contract_case_matches() {
    let directory = concat!(env!("CARGO_MANIFEST_DIR"), "/tests/contracts");
    let mut cases = 0;
    for entry in std::fs::read_dir(directory).unwrap() {
        let path = entry.unwrap().path();
        if path.extension().is_none_or(|extension| extension != "json") {
            continue;
        }
        let case: Value = serde_json::from_str(&std::fs::read_to_string(&path).unwrap()).unwrap();
        let actual = run(case["operation"].as_str().unwrap(), &case["input"]);
        assert_eq!(actual, case["expected"], "{}", path.display());
        cases += 1;
    }
    assert!(cases > 0);
}
