//! The narration timeline contract: a finished chapter file says which source range every
//! stretch of its audio speaks, so a client highlights what is heard instead of estimating it
//! from the chapter length. All texts here are synthetic.
use super::*;
use crate::epub::footnote_narration::SpokenChapter;
use crate::epub::NoteMark;
use crate::tts_preferences::FootnoteNarration;

/// One stretch of narration as a client reads it: when it plays and what it speaks.
#[derive(Debug, Clone, PartialEq)]
struct Stretch {
    start: f64,
    /// `None`: the stretch lasts until the end of the file.
    duration: Option<f64>,
    /// Scalar offset and length in the chapter text.
    source: (usize, usize),
    /// The number of the narrated footnote, while one is read.
    note: Option<String>,
}

fn stretch(value: &serde_json::Value) -> Stretch {
    Stretch {
        start: value["audioStart"].as_f64().unwrap_or(0.0),
        duration: value["duration"].as_f64(),
        source: (
            value["sourceOffset"].as_u64().unwrap() as usize,
            value["sourceLength"].as_u64().unwrap() as usize,
        ),
        note: value["note"]["number"].as_str().map(str::to_owned),
    }
}

/// The timeline a client reads from the leading tag of a finished chapter file.
fn timeline(file: &[u8]) -> Vec<Stretch> {
    crate::narration_timeline_json(file)
        .map(|json| serde_json::from_str::<serde_json::Value>(&json).unwrap())
        .and_then(|value| value["spans"].as_array().cloned())
        .unwrap_or_default()
        .iter()
        .map(stretch)
        .collect()
}

/// What each streamed chunk says about itself (`None`: the chunk does not say).
fn anchors(chunks: &[Vec<u8>]) -> Vec<Option<((usize, usize), Option<String>)>> {
    chunks
        .iter()
        .map(|chunk| {
            let json = crate::chunk_anchor_json(chunk)?;
            let anchor = stretch(&serde_json::from_str(&json).unwrap());
            Some((anchor.source, anchor.note))
        })
        .collect()
}

fn sources(timeline: &[Stretch]) -> Vec<((usize, usize), Option<String>)> {
    timeline
        .iter()
        .map(|stretch| (stretch.source, stretch.note.clone()))
        .collect()
}

/// The source range heard at `seconds` of the file.
fn heard(timeline: &[Stretch], seconds: f64) -> Option<(usize, usize)> {
    timeline
        .iter()
        .find(|stretch| {
            stretch.start <= seconds
                && stretch
                    .duration
                    .is_none_or(|duration| seconds < stretch.start + duration)
        })
        .map(|stretch| stretch.source)
}

/// Scalar offset and length of each part in the parts joined by one space.
fn ranges(parts: &[&str]) -> Vec<(usize, usize)> {
    let mut start = 0;
    parts
        .iter()
        .map(|part| {
            let range = (start, part.chars().count());
            start += range.1 + 1;
            range
        })
        .collect()
}

struct Narrated {
    chunks: Vec<Vec<u8>>,
    file: Vec<u8>,
}

/// Narrates `text` as the worker does for one chapter and finishes the chapter file.
fn narrate(
    text: &str,
    paragraph_ends: &[usize],
    heading_ends: &[usize],
    spoken: Option<&SpokenChapter>,
    streamed: bool,
) -> Narrated {
    let root = tempfile::tempdir().unwrap();
    let chunks = Arc::new(Mutex::new(Vec::new()));
    let captured = chunks.clone();
    let mut worker = chunk_worker(root.path(), Arc::new(Mutex::new(Vec::new())));
    if streamed {
        worker = worker.with_streaming_chunks(Arc::new(move |_, _, bytes| {
            captured.lock().unwrap().push(bytes.to_vec());
            true
        }));
    }
    *worker.source_identity.lock().unwrap() = Some("timeline-book".into());
    let output = root.path().join("chapter.mp3");
    worker
        .synthesize_preferences_at_generation(
            &preference_test_request(),
            &chunk_preferences(),
            text,
            &output,
            0,
            Some("pt-BR"),
            &std::sync::atomic::AtomicBool::new(false),
            &Mutex::new(Vec::new()),
            1,
            None,
            paragraph_ends,
            heading_ends,
            spoken,
            None,
        )
        .unwrap();
    crate::audio::finalize_mp3(&output).unwrap();
    let file = fs::read(&output).unwrap();
    crate::pcm::validate_mp3(&file).unwrap();
    let chunks = chunks.lock().unwrap().clone();
    Narrated { chunks, file }
}

fn note(reference_end: usize, text: &str, body: std::ops::Range<usize>) -> NoteMark {
    NoteMark {
        reference_end,
        label: Some("1".into()),
        text: text.into(),
        body: Some(body),
    }
}

/// Runs a whole listening job that starts at `from` and returns the chapter text offset the
/// manifest reports, the chapter text and the finished chapter file.
fn listen_from(paragraphs: &[&str], from: &str) -> (usize, String, Vec<u8>) {
    let root = tempfile::tempdir().unwrap();
    let input = root.path().join("paragraphs.epub");
    platform_test_book_with_text(&input, &paragraphs.join("</p><p>"));
    let book =
        crate::epub::parse_epub(std::io::BufReader::new(fs::File::open(&input).unwrap())).unwrap();
    let source = book.chapters[0].text.clone();
    let offset = source[..source.find(from).unwrap()].chars().count();
    let control = crate::conversion_control::ConversionControl::new();
    control
        .set_listening_position(crate::tts_session::ListeningPosition {
            version: 2,
            chapter_index: 0,
            text_offset: offset,
            anchor: None,
        })
        .unwrap();
    let worker = chunk_worker(root.path(), Arc::new(Mutex::new(Vec::new()))).with_control(control);
    let mut request = preference_test_request();
    request.input = input;
    request.job_id = "from-paragraph".into();
    request.engine = Some("chunk-contract".into());
    request.tts_preferences = Some(chunk_preferences());
    let manifest = worker.run(request).unwrap();
    let output = worker
        .config
        .paths
        .output_dir
        .join("from-paragraph")
        .join(&manifest.chapters[0].filename);
    (
        manifest.chapters[0].text_offset,
        source,
        fs::read(output).unwrap(),
    )
}

fn offset_of(source: &str, needle: &str) -> (usize, usize) {
    (
        source[..source.find(needle).unwrap()].chars().count(),
        needle.chars().count(),
    )
}

#[test]
fn a_finished_chapter_maps_every_stretch_of_audio_to_the_text_it_speaks() {
    // A heading and three paragraphs: each is narrated as its own segment, with its pause.
    let parts = [
        "Titulo do capitulo.",
        "Primeiro paragrafo do texto.",
        "Segundo paragrafo do texto.",
        "Terceiro paragrafo do texto.",
    ];
    let text = parts.join(" ");
    let expected = ranges(&parts);
    let ends: Vec<usize> = expected.iter().map(|(start, len)| start + len).collect();
    let narrated = narrate(&text, &ends, &ends[..1], None, true);
    let timeline = timeline(&narrated.file);
    assert_eq!(
        sources(&timeline),
        expected
            .iter()
            .map(|range| (*range, None))
            .collect::<Vec<_>>(),
        "The finished file maps its audio to the heading and to each paragraph"
    );
    assert_eq!(
        anchors(&narrated.chunks),
        sources(&timeline).into_iter().map(Some).collect::<Vec<_>>(),
        "Streamed chunks and the finished file tell the same story"
    );
    // The stretches are contiguous, start at zero and last as long as their chunks.
    assert_eq!(timeline[0].start, 0.0);
    for (index, stretch) in timeline.iter().enumerate() {
        let duration = stretch.duration.expect("measured duration");
        let chunk = crate::pcm::mp3_duration_seconds(&narrated.chunks[index]).unwrap();
        assert!(
            (duration - chunk).abs() < 0.06,
            "stretch {index}: {duration} vs chunk {chunk}"
        );
        if let Some(next) = timeline.get(index + 1) {
            assert!((stretch.start + duration - next.start).abs() < 1e-5);
        }
    }
    let total = crate::pcm::mp3_duration_seconds(&narrated.file).unwrap();
    let last = timeline.last().unwrap();
    assert!((last.start + last.duration.unwrap() - total).abs() < 0.06);
    // The highlight advances exactly at each paragraph boundary, and a seek into the middle
    // of the chapter lands on the paragraph spoken there.
    for (index, stretch) in timeline.iter().enumerate() {
        let duration = stretch.duration.unwrap();
        assert_eq!(
            heard(&timeline, stretch.start + 0.001),
            Some(expected[index])
        );
        assert_eq!(
            heard(&timeline, stretch.start + duration - 0.001),
            Some(expected[index])
        );
    }
    let middle = timeline[2].start + timeline[2].duration.unwrap() / 2.0;
    assert_eq!(heard(&timeline, middle), Some(expected[2]));
}

#[test]
fn a_chapter_converted_without_a_listener_carries_the_same_timeline() {
    let parts = ["Primeiro paragrafo.", "Segundo paragrafo."];
    let expected = ranges(&parts);
    let ends: Vec<usize> = expected.iter().map(|(start, len)| start + len).collect();
    let narrated = narrate(&parts.join(" "), &ends, &[], None, false);
    assert_eq!(
        sources(&timeline(&narrated.file)),
        expected
            .iter()
            .map(|range| (*range, None))
            .collect::<Vec<_>>(),
        "A download has the timeline too, not only audio that was streamed"
    );
}

#[test]
fn playing_from_a_paragraph_starts_the_timeline_at_that_paragraph() {
    let paragraphs = [
        "Primeiro paragrafo curto.",
        "Segundo paragrafo curto.",
        "Terceiro paragrafo curto.",
    ];
    let (text_offset, source, file) = listen_from(&paragraphs, "Segundo");
    let second = offset_of(&source, paragraphs[1]);
    let third = offset_of(&source, paragraphs[2]);
    assert_eq!(text_offset, second.0);
    let timeline = timeline(&file);
    assert_eq!(
        sources(&timeline),
        [(second, None), (third, None)],
        "The audio starts at the second paragraph and says so in chapter coordinates"
    );
    assert_eq!(heard(&timeline, 0.0), Some(second));
    let later = timeline[1].start + 0.01;
    assert_eq!(heard(&timeline, later), Some(third));
}

#[test]
fn playing_from_the_last_paragraph_maps_a_single_segment_file() {
    let paragraphs = ["Primeiro paragrafo curto.", "Ultimo paragrafo curto."];
    let (text_offset, source, file) = listen_from(&paragraphs, "Ultimo");
    let last = offset_of(&source, paragraphs[1]);
    assert_eq!(text_offset, last.0);
    let timeline = timeline(&file);
    assert_eq!(sources(&timeline), [(last, None)]);
    assert_eq!(heard(&timeline, 0.0), Some(last));
    let total = crate::pcm::mp3_duration_seconds(&file).unwrap();
    assert_eq!(heard(&timeline, total / 2.0), Some(last));
}

#[test]
fn a_narrated_footnote_holds_its_reference_and_later_text_keeps_its_offsets() {
    // The note body sits at the end of the chapter and is read at its reference instead.
    let parts = [
        "Texto antes 1",
        "e depois.",
        "Paragrafo seguinte.",
        "Corpo da nota.",
    ];
    let text = parts.join(" ");
    let range = ranges(&parts);
    let ends = [
        range[1].0 + range[1].1,
        range[2].0 + range[2].1,
        range[3].0 + range[3].1,
    ];
    let body = range[3].0..range[3].0 + range[3].1;
    let spoken = SpokenChapter::derive(
        &text,
        0,
        &ends,
        &[],
        &[note(range[0].1, parts[3], body)],
        FootnoteNarration::Inline,
        Some("pt-BR"),
    )
    .unwrap();
    let narrated = narrate(
        &spoken.text,
        &spoken.paragraph_ends,
        &spoken.heading_ends,
        Some(&spoken),
        true,
    );
    // While the note is read the narration holds the text spoken just before it, up to the
    // reference label; the text after the note keeps its own offsets.
    let held = (range[0].0, "Texto antes".chars().count());
    let expected = [
        (range[0], None),
        (held, Some("1".to_owned())),
        (range[1], None),
        (range[2], None),
    ];
    let mut streamed = anchors(&narrated.chunks);
    streamed.dedup();
    assert_eq!(
        streamed,
        expected.iter().cloned().map(Some).collect::<Vec<_>>(),
        "Every streamed chunk says what it speaks, the narrated note included"
    );
    let timeline = timeline(&narrated.file);
    let mut stretches = sources(&timeline);
    stretches.dedup();
    assert_eq!(stretches, expected);
    let reading_note = timeline
        .iter()
        .find(|stretch| stretch.note.is_some())
        .unwrap();
    let inside = reading_note.start + reading_note.duration.unwrap() / 2.0;
    assert_eq!(heard(&timeline, inside), Some(held));
    let after = timeline
        .iter()
        .find(|stretch| stretch.source == range[2])
        .unwrap();
    assert_eq!(heard(&timeline, after.start + 0.01), Some(range[2]));
}

#[test]
fn a_footnote_after_a_sentence_holds_that_sentence_and_not_its_label() {
    // The label follows the period, where a reader shows it with the next sentence.
    let sentence = "Primeira frase termina aqui.";
    let parts = [
        "Primeira frase termina aqui. 1",
        "Segunda frase segue depois.",
        "Corpo da nota.",
    ];
    let text = parts.join(" ");
    let range = ranges(&parts);
    let ends = [range[1].0 + range[1].1, range[2].0 + range[2].1];
    let body = range[2].0..range[2].0 + range[2].1;
    let spoken = SpokenChapter::derive(
        &text,
        0,
        &ends,
        &[],
        &[note(range[0].1, parts[2], body)],
        FootnoteNarration::Inline,
        Some("pt-BR"),
    )
    .unwrap();
    let narrated = narrate(
        &spoken.text,
        &spoken.paragraph_ends,
        &spoken.heading_ends,
        Some(&spoken),
        true,
    );
    let held = Some((0, sentence.chars().count()));
    let streamed = anchors(&narrated.chunks)
        .into_iter()
        .flatten()
        .find(|(_, note)| note.is_some())
        .map(|(source, _)| source);
    assert_eq!(
        streamed, held,
        "The streamed note holds the sentence it annotates"
    );
    let timeline = timeline(&narrated.file);
    let reading_note = timeline.iter().find(|stretch| stretch.note.is_some());
    assert_eq!(reading_note.map(|stretch| stretch.source), held);
    let after = reading_note.map_or(0.0, |note| note.start + note.duration.unwrap_or(0.0));
    assert_eq!(heard(&timeline, after + 0.01), Some(range[1]));
}

#[test]
fn a_skipped_note_body_never_shifts_the_text_after_it() {
    // The body sits inside the paragraph and is not narrated at all.
    let parts = ["Antes da nota 1", "Corpo da nota.", "e depois dela."];
    let text = parts.join(" ");
    let range = ranges(&parts);
    let body = range[1].0..range[1].0 + range[1].1;
    let spoken = SpokenChapter::derive(
        &text,
        0,
        &[text.chars().count()],
        &[],
        &[note(range[0].1, parts[1], body)],
        FootnoteNarration::Skip,
        Some("pt-BR"),
    )
    .unwrap();
    assert_eq!(spoken.text, "Antes da nota 1 e depois dela.");
    let narrated = narrate(
        &spoken.text,
        &spoken.paragraph_ends,
        &spoken.heading_ends,
        Some(&spoken),
        true,
    );
    let expected = [(range[0], None), (range[2], None)];
    assert_eq!(
        anchors(&narrated.chunks),
        expected.iter().cloned().map(Some).collect::<Vec<_>>(),
        "No chunk spans the skipped body, so each one maps to one source range"
    );
    assert_eq!(sources(&timeline(&narrated.file)), expected);
}

#[test]
fn a_book_export_carries_no_chapter_timeline() {
    // Chapter coordinates mean nothing in a file that joins several chapters.
    let root = tempfile::tempdir().unwrap();
    let mut paths = Vec::new();
    for name in ["one", "two"] {
        let parts = ["Primeiro paragrafo.", "Segundo paragrafo."];
        let expected = ranges(&parts);
        let ends: Vec<usize> = expected.iter().map(|(start, len)| start + len).collect();
        let path = root.path().join(format!("{name}.mp3"));
        fs::write(
            &path,
            narrate(&parts.join(" "), &ends, &[], None, false).file,
        )
        .unwrap();
        paths.push(path);
    }
    let paths: Vec<&Path> = paths.iter().map(PathBuf::as_path).collect();
    let mut book = Vec::new();
    crate::audio::join_mp3_files(&paths, &mut book).unwrap();
    crate::pcm::validate_mp3(&book).unwrap();
    assert_eq!(timeline(&book), Vec::new());
    assert_eq!(crate::chunk_anchor_json(&book), None);
}
