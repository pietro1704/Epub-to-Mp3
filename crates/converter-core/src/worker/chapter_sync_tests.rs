use super::*;

#[test]
fn finished_chapter_artifact_syncs_once_regardless_of_chunk_count() {
    use crate::tts_preferences::{TtsPreferences, TtsSelection};

    let temp = tempfile::tempdir().unwrap();
    let input = temp.path().join("many-chunks.epub");
    let body = (1..=12)
        .map(|index| {
            format!(
                "Paragraph number {index} carries enough distinct narration words so the segmenter splits this chapter into several independent audio chunks before the finished chapter artifact is published."
            )
        })
        .collect::<Vec<_>>()
        .join("</p><p>");
    platform_test_book_with_text(&input, &body);

    let config = AppConfig::from_paths(crate::paths::resolve_paths_from(
        std::iter::empty::<(String, String)>(),
        temp.path().to_path_buf(),
    ));
    let mut worker = ConversionWorker::new(config).unwrap();
    let chunks_rendered = Arc::new(AtomicUsize::new(0));
    let count = chunks_rendered.clone();
    worker.test_edge = Some(Arc::new(move |_| {
        count.fetch_add(1, Ordering::AcqRel);
        Ok(crate::pcm::encode_wav_mp3(&test_system_wav()).unwrap())
    }));

    let mut request = preference_test_request();
    request.input = input;
    request.job_id = "sync-all-per-artifact".into();
    request.tts_preferences = Some(TtsPreferences {
        footnote_narration: Default::default(),
        silence_trim: Default::default(),
        punctuation_narration: Default::default(),
        language_voices: Default::default(),
        policy_version: None,
        primary: TtsSelection {
            session: None,
            engine: "edge".into(),
            model_id: None,
            voice: Some("pt-BR-FranciscaNeural".into()),
        },
        secondary: None,
        allow_online_fallback: true,
    });

    let before = crate::cache::sync_all_calls();
    let result = worker.run(request.clone()).unwrap();
    let syncs = crate::cache::sync_all_calls() - before;

    let rendered = chunks_rendered.load(Ordering::Acquire);
    assert!(
        rendered >= 4,
        "fixture must synthesize multiple chunks (got {rendered})"
    );
    assert_eq!(
        syncs, 1,
        "converting a {rendered}-chunk chapter called sync_all {syncs} times instead of once for the finished artifact"
    );
    let output = worker
        .config
        .paths
        .output_dir
        .join(&request.job_id)
        .join(&result.chapters[0].filename);
    assert!(retained_chapter_audio_is_intact(&output));
    crate::audio::validate_audio(&output, 100).unwrap();
}
