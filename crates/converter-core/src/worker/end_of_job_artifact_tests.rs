fn covered_two_chapter_book(path: &Path) {
    let mut cover = std::io::Cursor::new(Vec::new());
    image::RgbImage::from_pixel(4, 4, image::Rgb([200, 40, 40]))
        .write_to(&mut cover, image::ImageFormat::Png)
        .unwrap();
    let package = "<package xmlns:dc=\"x\"><metadata><dc:title>Covered book</dc:title><dc:language>en</dc:language></metadata><manifest><item id=\"a\" href=\"a.xhtml\" media-type=\"application/xhtml+xml\"/><item id=\"b\" href=\"b.xhtml\" media-type=\"application/xhtml+xml\"/><item id=\"art\" href=\"art.png\" media-type=\"image/png\" properties=\"cover-image\"/></manifest><spine><itemref idref=\"a\"/><itemref idref=\"b\"/></spine></package>";
    let bytes = epub_fixture::epub_bytes(
        [
            (
                "META-INF/container.xml",
                b"<container><rootfiles><rootfile full-path=\"content.opf\"/></rootfiles></container>".to_vec(),
            ),
            ("content.opf", package.as_bytes().to_vec()),
            (
                "a.xhtml",
                b"<html><body><h1>One</h1><p>The first chapter speaks.</p></body></html>".to_vec(),
            ),
            (
                "b.xhtml",
                b"<html><body><h1>Two</h1><p>The second chapter speaks.</p></body></html>".to_vec(),
            ),
            ("art.png", cover.into_inner()),
        ],
        zip::write::SimpleFileOptions::default(),
    );
    fs::write(path, bytes).unwrap();
}

#[test]
fn embedded_job_writes_no_archive_and_leaves_chapters_untouched_after_the_last_chapter() {
    let root = tempfile::tempdir().unwrap();
    let paths = crate::paths::resolve_paths_from(
        std::collections::HashMap::<String, String>::new(),
        root.path().to_path_buf(),
    );
    let completed = Arc::new(Mutex::new(Vec::<(PathBuf, Vec<u8>)>::new()));
    let recorded = Arc::clone(&completed);
    let mut worker = ConversionWorker::new(AppConfig::from_paths(paths))
        .unwrap()
        .with_chapter_completed(Arc::new(move |event: ChapterCompletionEvent| {
            let bytes = fs::read(&event.audio_path).unwrap();
            recorded.lock().unwrap().push((event.audio_path, bytes));
        }));
    worker.test_edge = Some(Arc::new(|_| {
        Ok(crate::pcm::encode_wav_mp3(&test_system_wav()).unwrap())
    }));
    let input = root.path().join("covered.epub");
    covered_two_chapter_book(&input);
    let manifest = worker
        .run(ConversionRequest {
            chapter_per_file: false,
            tts_preferences: None,
            models_root: None,
            input,
            job_id: "embedded-artifacts".into(),
            engine: Some("edge".into()),
            voice: None,
            language: Some("en".into()),
            piper_model: None,
            piper_config: None,
            chapter_indices: None,
            no_parallel: true,
        })
        .unwrap();
    assert!(manifest.cover.is_some(), "fixture must carry a cover");
    let completed = completed.lock().unwrap();
    assert_eq!(completed.len(), 2);
    for (path, bytes) in completed.iter() {
        assert!(
            fs::read(path).unwrap() == *bytes,
            "{} was rewritten after its chapter completed",
            path.display()
        );
        let tag = id3::Tag::read_from_path(path).unwrap();
        assert!(
            tag.pictures()
                .any(|picture| picture.picture_type == id3::frame::PictureType::CoverFront),
            "{} lacks the book cover",
            path.display()
        );
    }
    let output = worker.config.paths.output_dir.join("embedded-artifacts");
    let archives = fs::read_dir(&output)
        .unwrap()
        .filter_map(Result::ok)
        .filter(|entry| entry.path().extension().is_some_and(|ext| ext == "zip"))
        .map(|entry| entry.file_name())
        .collect::<Vec<_>>();
    assert!(
        archives.is_empty(),
        "an embedded job must not write an archive: {archives:?}"
    );
}
