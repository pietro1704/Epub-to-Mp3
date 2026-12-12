//! Runs the shared contract cases in `tests/contracts`.
use converter_core::chapter_downloads::{ChapterDownloadEvent, ChapterDownloads};
use converter_core::narration_pairing::NarrationPairing;
use converter_core::playback_clock::clock_seconds;
use serde_json::{json, Value};

fn run(operation: &str, input: &Value) -> Value {
    match operation {
        "narratedQuotationMarks" => {
            let passages: Vec<String> = input["passages"]
                .as_array()
                .unwrap()
                .iter()
                .map(|passage| {
                    let spoken = converter_core::punctuation_narration::narration_text_json(
                        &passage.to_string(),
                    )
                    .unwrap();
                    serde_json::from_str(&spoken).unwrap()
                })
                .collect();
            json!({"passages": passages})
        }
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
        "conversionChapterProgress" => {
            let output =
                converter_core::conversion_chapter_progress::conversion_chapter_progress_json(
                    &input.to_string(),
                )
                .unwrap();
            serde_json::from_str(&output).unwrap()
        }
        "conversionQueue" => {
            let output =
                converter_core::conversion_queue::conversion_queue_json(&input.to_string())
                    .unwrap();
            serde_json::from_str(&output).unwrap()
        }
        "libraryRecentOrder" => {
            let output =
                converter_core::library_order::recent_order_json(&input.to_string()).unwrap();
            serde_json::from_str(&output).unwrap()
        }
        "chapterDurationEstimate" => {
            let output = converter_core::chapter_duration::chapter_duration_estimates_json(
                &input.to_string(),
            )
            .unwrap();
            serde_json::from_str(&output).unwrap()
        }
        "chapterWordCount" => {
            let words: Vec<usize> = input["texts"]
                .as_array()
                .unwrap()
                .iter()
                .map(|entry| {
                    let text = entry["text"].as_str().unwrap();
                    let offset = entry["textOffset"].as_u64().unwrap_or(0);
                    converter_core::chapter_duration::word_count_from_offset(
                        text,
                        usize::try_from(offset).unwrap(),
                    )
                })
                .collect();
            json!({ "words": words })
        }
        "sentenceTiming" => {
            let results: Vec<Value> = input["chapters"]
                .as_array()
                .unwrap()
                .iter()
                .map(|chapter| {
                    let output =
                        converter_core::sentence_spans::sentence_timing_json(&chapter.to_string())
                            .unwrap();
                    serde_json::from_str(&output).unwrap()
                })
                .collect();
            json!({ "results": results })
        }
        "playbackClock" => {
            let times = input["times"].as_array().unwrap().iter();
            let seconds: Vec<f64> = times
                .map(|time| {
                    let audio = time["audioSeconds"].as_f64().unwrap();
                    clock_seconds(audio, time["speed"].as_f64().unwrap())
                })
                .collect();
            json!({ "seconds": seconds })
        }
        "playbackResumeRewind" => {
            let rewinds: Vec<Value> = input["resumes"]
                .as_array()
                .unwrap()
                .iter()
                .map(|resume| {
                    let output =
                        converter_core::resume_rewind::resume_rewind_json(&resume.to_string())
                            .unwrap();
                    serde_json::from_str(&output).unwrap()
                })
                .collect();
            json!({ "rewinds": rewinds })
        }
        "followPairing" => {
            let page = |value: &Value| value.as_u64().map(|page| u32::try_from(page).unwrap());
            let mut pairing = NarrationPairing::default();
            let mut turns = Vec::new();
            for step in input["steps"].as_array().unwrap() {
                match step["type"].as_str().unwrap() {
                    "manualTurn" => pairing.suspend_after_manual_turn(),
                    "resume" => pairing.resume(),
                    "narrated" => turns.push(pairing.target_page(
                        page(&step["shown"]).unwrap(),
                        page(&step["narrated"]),
                        step["follow"].as_bool().unwrap(),
                    )),
                    other => panic!("unknown follow step {other}"),
                }
            }
            json!({ "turns": turns })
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

#[test]
fn conversion_chapter_progress_lists_playable_chapters_of_a_running_job() {
    let request = serde_json::json!({"status": "running",
        "chapters": [{"index": 0, "title": "One"}, {"index": 1, "title": "Two"}],
        "events": [{"kind": "completed", "index": 0, "audioPath": "/a.mp3"}]});
    let answer: serde_json::Value = serde_json::from_str(
        &converter_core::conversion_chapter_progress::conversion_chapter_progress_json(
            &request.to_string(),
        )
        .unwrap(),
    )
    .unwrap();
    assert_eq!(answer["chapters"][0]["playable"], true);
    assert_eq!(answer["ready"], 1);
    assert_eq!(answer["converting"], true);
}
