use super::*;
use serde_json::json;

fn run(
    f: fn(&str) -> Result<String, serde_json::Error>,
    request: serde_json::Value,
) -> serde_json::Value {
    serde_json::from_str(&f(&request.to_string()).unwrap()).unwrap()
}

#[test]
fn a_book_with_its_own_speed_uses_it_otherwise_the_general_speed() {
    let own = run(
        read_json,
        json!({"position": {"chapter": 2, "playbackSpeed": 1.5}, "defaultSpeed": 1.0}),
    );
    assert_eq!(own, json!({"speed": 1.5, "source": "book"}));
    let general = run(
        read_json,
        json!({"position": {"chapter": 2}, "defaultSpeed": 1.25}),
    );
    assert_eq!(general, json!({"speed": 1.25, "source": "default"}));
    let none = run(read_json, json!({"position": null, "defaultSpeed": 1.0}));
    assert_eq!(none, json!({"speed": 1.0, "source": "default"}));
}

#[test]
fn an_unusable_stored_speed_falls_back_to_the_general_one() {
    let answer = run(
        read_json,
        json!({"position": {"playbackSpeed": 0.0}, "defaultSpeed": 1.0}),
    );
    assert_eq!(answer, json!({"speed": 1.0, "source": "default"}));
}

#[test]
fn writing_a_speed_keeps_the_rest_of_the_position() {
    let saved = run(
        write_json,
        json!({"position": {"chapter": 4, "offset": 90}, "speed": 2.0}),
    );
    assert_eq!(
        saved,
        json!({"position": {"chapter": 4, "offset": 90, "playbackSpeed": 2.0}})
    );
    let created = run(write_json, json!({"position": null, "speed": 0.75}));
    assert_eq!(created, json!({"position": {"playbackSpeed": 0.75}}));
}

#[test]
fn writing_no_speed_returns_the_book_to_the_general_speed() {
    let cleared = run(
        write_json,
        json!({"position": {"chapter": 4, "playbackSpeed": 2.0}, "speed": null}),
    );
    assert_eq!(cleared, json!({"position": {"chapter": 4}}));
}

#[test]
fn writing_an_out_of_range_speed_is_refused() {
    for speed in [0.0, -1.0, 0.1, 9.0] {
        assert!(write_json(&json!({"position": null, "speed": speed}).to_string()).is_err());
    }
}
