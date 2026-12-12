use converter_core::tts_preferences::TtsPreferences;
use converter_core::tts_session::request_cache_material;

#[test]
fn the_independent_punctuation_switches_change_audio_cache_identity() {
    let material = |json| {
        let preferences: TtsPreferences = serde_json::from_str(json).unwrap();
        request_cache_material("She said (\"yes\").", Some("en-US"), &preferences, &[]).unwrap()
    };
    let default = material("{}");
    let all_enabled = material(r#"{"punctuation_narration":{"quotes":true,"parentheses":true}}"#);
    let quotes_off = material(r#"{"punctuation_narration":{"quotes":false}}"#);
    let parentheses_off = material(r#"{"punctuation_narration":{"parentheses":false}}"#);
    let all_disabled =
        material(r#"{"punctuation_narration":{"quotes":false,"parentheses":false}}"#);
    assert_eq!(default, all_enabled);
    assert_ne!(default, quotes_off);
    assert_ne!(default, parentheses_off);
    assert_ne!(quotes_off, parentheses_off);
    assert_ne!(quotes_off, all_disabled);
    assert_ne!(parentheses_off, all_disabled);
}
