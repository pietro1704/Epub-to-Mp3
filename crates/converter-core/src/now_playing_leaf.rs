//! The contents entry being narrated, for Now Playing and the media notification
//! (card NOW-PLAYING-LEAF-CHAPTER-20261214).
//!
//! A chapter is one book file; the book's contents list points into it with `#fragment`
//! anchors, so one file can hold a parent entry and several nested entries. Lock-screen and
//! notification controls must show the smallest entry that contains the narrated text, never a
//! parent that merely encloses it, and its elapsed time and duration, not the file's. Entries are
//! ordered as they appear in the book; each one spans from its own start to the start of the next
//! entry of any depth. Times inside a chapter file follow the text proportionally.
use serde::{Deserialize, Serialize};
use std::collections::HashMap;

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct TocNode {
    pub title: String,
    #[serde(default)]
    pub chapter_index: Option<usize>,
    #[serde(default)]
    pub fragment: Option<String>,
    #[serde(default)]
    pub children: Vec<TocNode>,
}

#[derive(Debug, Deserialize)]
#[serde(rename_all = "camelCase")]
pub struct LeafRequest {
    pub toc: Vec<TocNode>,
    /// Fragment id to scalar offset, per 1-based chapter index (as a string key).
    #[serde(default)]
    pub anchors: HashMap<String, HashMap<String, usize>>,
    /// The playing chapter, 1-based like the contents list.
    pub chapter_index: usize,
    pub chapter_text_length: usize,
    #[serde(default)]
    pub text_offset: Option<usize>,
    /// Where the audio of this chapter starts in its text (a listening that began inside the
    /// chapter); 0 for audio of the whole chapter.
    #[serde(default)]
    pub audio_start_offset: usize,
    pub position_seconds: f64,
    pub duration_seconds: f64,
}

#[derive(Debug, PartialEq, Serialize)]
#[serde(rename_all = "camelCase")]
pub struct Leaf {
    pub title: String,
    /// Book number of the entry, like `2.1`.
    pub number: String,
    pub start_seconds: f64,
    pub end_seconds: f64,
    pub duration_seconds: f64,
    pub elapsed_seconds: f64,
}

struct Flat<'a> {
    node: &'a TocNode,
    number: String,
    chapter: usize,
    offset: usize,
}

fn flatten<'a>(
    nodes: &'a [TocNode],
    prefix: &str,
    anchors: &HashMap<String, HashMap<String, usize>>,
    out: &mut Vec<Flat<'a>>,
) {
    for (position, node) in nodes.iter().enumerate() {
        let number = if prefix.is_empty() {
            format!("{}", position + 1)
        } else {
            format!("{prefix}.{}", position + 1)
        };
        if let Some(chapter) = node.chapter_index {
            let offset = node
                .fragment
                .as_ref()
                .and_then(|fragment| anchors.get(&chapter.to_string())?.get(fragment).copied())
                .unwrap_or(0);
            out.push(Flat {
                node,
                number: number.clone(),
                chapter,
                offset,
            });
        }
        flatten(&node.children, &number, anchors, out);
    }
}

/// The entry narrated at the request's position, or `None` when the contents list has none.
pub fn narrated_leaf(request: &LeafRequest) -> Option<Leaf> {
    let mut entries = Vec::new();
    flatten(&request.toc, "", &request.anchors, &mut entries);
    // Document order: by chapter, then by anchor; stable for entries that share a start.
    entries.sort_by_key(|entry| (entry.chapter, entry.offset));
    let length = request.chapter_text_length.max(1);
    let audio_start = request.audio_start_offset.min(length - 1);
    let span = (length - audio_start) as f64;
    let duration = request.duration_seconds.max(0.0);
    let offset = request.text_offset.unwrap_or_else(|| {
        if duration > 0.0 {
            audio_start + ((request.position_seconds / duration).clamp(0.0, 1.0) * span) as usize
        } else {
            audio_start
        }
    });
    let here = (request.chapter_index, offset);
    // Last entry that starts at or before the position; before every entry, the first one.
    let at = entries
        .iter()
        .rposition(|entry| (entry.chapter, entry.offset) <= here)
        .unwrap_or(0);
    let entry = entries.get(at)?;
    let start_offset = if entry.chapter == request.chapter_index {
        entry.offset
    } else {
        0
    };
    let end_offset = entries
        .get(at + 1)
        .filter(|next| next.chapter == request.chapter_index)
        .map_or(length, |next| next.offset.min(length));
    let seconds =
        |offset: usize| duration * (offset.clamp(audio_start, length) - audio_start) as f64 / span;
    let (start, end) = (seconds(start_offset), seconds(end_offset.max(start_offset)));
    Some(Leaf {
        title: entry.node.title.clone(),
        number: entry.number.clone(),
        start_seconds: start,
        end_seconds: end,
        duration_seconds: end - start,
        elapsed_seconds: (request.position_seconds - start).clamp(0.0, end - start),
    })
}

/// [`LeafRequest`] JSON in, [`Leaf`] JSON (or `null`) out.
pub fn narrated_leaf_json(request_json: &str) -> Result<String, serde_json::Error> {
    let request: LeafRequest = serde_json::from_str(request_json)?;
    serde_json::to_string(&narrated_leaf(&request))
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Part I (chapter 1, file start) holds sections A (#a) and B (#b); chapter 2 is Part II.
    fn request(chapter: usize, offset: usize, position: f64) -> String {
        serde_json::json!({
            "toc": [
                {"title": "Part I", "chapterIndex": 1, "children": [
                    {"title": "A", "chapterIndex": 1, "fragment": "a"},
                    {"title": "B", "chapterIndex": 1, "fragment": "b"}]},
                {"title": "Part II", "chapterIndex": 2}],
            "anchors": {"1": {"a": 100, "b": 600}},
            "chapterIndex": chapter, "chapterTextLength": 1000,
            "textOffset": offset, "positionSeconds": position, "durationSeconds": 100.0,
        })
        .to_string()
    }

    fn leaf(chapter: usize, offset: usize, position: f64) -> Leaf {
        let request: LeafRequest =
            serde_json::from_str(&request(chapter, offset, position)).unwrap();
        narrated_leaf(&request).unwrap()
    }

    #[test]
    fn a_nested_section_is_shown_instead_of_the_part_that_encloses_it() {
        let b = leaf(1, 700, 70.0);
        assert_eq!((b.title.as_str(), b.number.as_str()), ("B", "1.2"));
        let a = leaf(1, 300, 30.0);
        assert_eq!((a.title.as_str(), a.number.as_str()), ("A", "1.1"));
    }

    #[test]
    fn times_are_those_of_the_entry_not_of_the_file() {
        let a = leaf(1, 300, 30.0);
        assert_eq!(a.start_seconds, 10.0);
        assert_eq!(a.end_seconds, 60.0);
        assert_eq!(a.duration_seconds, 50.0);
        assert_eq!(a.elapsed_seconds, 20.0);
        let b = leaf(1, 700, 70.0);
        assert_eq!(
            (b.start_seconds, b.end_seconds, b.elapsed_seconds),
            (60.0, 100.0, 10.0)
        );
    }

    #[test]
    fn the_text_before_the_first_nested_entry_belongs_to_the_part_itself() {
        let part = leaf(1, 50, 5.0);
        assert_eq!((part.title.as_str(), part.number.as_str()), ("Part I", "1"));
        assert_eq!((part.start_seconds, part.end_seconds), (0.0, 10.0));
    }

    #[test]
    fn the_next_file_shows_its_own_entry_and_the_offset_defaults_to_the_audio_position() {
        let two = leaf(2, 0, 0.0);
        assert_eq!(
            (
                two.title.as_str(),
                two.number.as_str(),
                two.duration_seconds
            ),
            ("Part II", "2", 100.0)
        );
        let json: LeafRequest = serde_json::from_value(serde_json::json!({
            "toc": [{"title": "X", "chapterIndex": 1}], "chapterIndex": 1,
            "chapterTextLength": 10, "positionSeconds": 5.0, "durationSeconds": 10.0,
        }))
        .unwrap();
        assert_eq!(narrated_leaf(&json).unwrap().title, "X");
    }

    #[test]
    fn audio_that_starts_inside_the_chapter_maps_time_from_its_own_start() {
        // Audio covers text 500..1000 in 50 s: entry B (600..) starts 10 s in, A is already over.
        let request: LeafRequest = serde_json::from_value(serde_json::json!({
            "toc": [{"title": "Part I", "chapterIndex": 1, "children": [
                {"title": "A", "chapterIndex": 1, "fragment": "a"},
                {"title": "B", "chapterIndex": 1, "fragment": "b"}]}],
            "anchors": {"1": {"a": 100, "b": 600}},
            "chapterIndex": 1, "chapterTextLength": 1000, "audioStartOffset": 500,
            "positionSeconds": 4.0, "durationSeconds": 50.0,
        }))
        .unwrap();
        let a = narrated_leaf(&request).unwrap();
        assert_eq!(
            (a.title.as_str(), a.start_seconds, a.end_seconds),
            ("A", 0.0, 10.0)
        );
        assert_eq!(a.elapsed_seconds, 4.0);
        let request = LeafRequest {
            position_seconds: 20.0,
            ..request
        };
        let b = narrated_leaf(&request).unwrap();
        assert_eq!(
            (
                b.title.as_str(),
                b.start_seconds,
                b.duration_seconds,
                b.elapsed_seconds
            ),
            ("B", 10.0, 40.0, 10.0)
        );
    }

    #[test]
    fn a_book_without_contents_has_no_entry() {
        assert_eq!(
            narrated_leaf_json(r#"{"toc":[],"chapterIndex":1,"chapterTextLength":5,"positionSeconds":0,"durationSeconds":1}"#)
                .unwrap(),
            "null"
        );
        assert!(narrated_leaf_json("nope").is_err());
    }
}
