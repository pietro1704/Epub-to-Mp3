//! The narration timeline of a finished chapter file: which source range every stretch of its
//! audio speaks.

/// The validated timeline of the leading ID3v2.3/2.4 tag of a chapter file, as a JSON object.
pub fn narration_timeline_json(_tag: &[u8]) -> Option<String> {
    None
}
