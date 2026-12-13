# Shared contract cases

One JSON file per case: `{operation, input, expected}`. `input` and `expected`
are the JSON that crosses the FFI/WASM boundary. Synthetic text only.

Every client keeps one runner that loads these files and compares its result for
the operations it binds: Rust `tests/contracts.rs`, Flutter
`shared_contracts_test.dart`. A new parity bug becomes a case.

| operation | boundary |
| --- | --- |
| `pdfReadingMap` | `converter_pdf_reading_map_json_v1` |
| `chapterDownloads` | `chapter_downloads::ChapterDownloads`; WASM binds it, FFI pending |
| `conversionQueue` | `converter_conversion_queue_json_v1`; WASM `conversion_queue_json_v1` |
| `conversionChapterProgress` | `converter_conversion_chapter_progress_json_v1`; WASM `conversion_chapter_progress_json_v1` |
| `libraryRecentOrder` | `converter_library_recent_order_json_v1`; WASM `library_recent_order_json_v1` |
| `narratedQuotationMarks` | `converter_narration_text_json_v1`; WASM `narration_text_json_v1`, one call per passage; `punctuationNarration` (quotes, parentheses, dashes, colons; dashes and colons default off) plus the book's own `bookPunctuationNarration` over it |
| `playbackResumeRewind` | `converter_playback_resume_rewind_json_v1`, one call per resume |
| `chapterDurationEstimate` | `converter_chapter_duration_estimates_json_v1`; WASM `chapter_duration_estimates_json_v1` |
| `chapterWordCount` | `chapter_duration::word_count_from_offset`; clients count words with it before `chapterDurationEstimate` |
| `playbackClock` | `playback_clock::clock_seconds`; clients mirror it |
| `followPairing` | `narration_pairing::NarrationPairing`; WASM `FollowPairing`, FFI `converter_follow_target_page_v1`; Apple mirrors it |
| `sentenceTiming` | `converter_sentence_timing_json_v1`, one call per chapter; WASM `sentence_timing_json_v1` |
Web runner: browser_runtime/shared_contracts.test.mjs (TTS_TEST_WASM_DIR).
