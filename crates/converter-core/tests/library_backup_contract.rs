use converter_core::library_backup::book_backup_exclusion_json;
use serde_json::{json, Value};

#[test]
fn book_backup_exclusion_round_trips_with_the_library_record() {
    let fixture: Value =
        serde_json::from_str(include_str!("fixtures/library_book_backup_exclusion.json")).unwrap();
    let mut metadata = fixture["input"]["metadata"].clone();
    let actual: Vec<Value> = fixture["input"]["steps"]
        .as_array()
        .unwrap()
        .iter()
        .map(|step| {
            let mut request = step.clone();
            request["metadata"] = metadata.clone();
            let response = book_backup_exclusion_json(&request.to_string()).unwrap();
            let response: Value = serde_json::from_str(&response).unwrap();
            metadata = response["metadata"].clone();
            response
        })
        .collect();
    assert_eq!(json!(actual), fixture["expected"]);
}
