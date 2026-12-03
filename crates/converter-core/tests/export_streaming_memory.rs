//! A single-file book export streams chapter audio into its staged file. Its own
//! test binary, because the peak-tracking allocator is process global.
#![cfg(not(target_arch = "wasm32"))]

use converter_core::audio::{
    export_mp3, finalize_mp3, ExportBook, ExportChapter, ExportFormat, ExportLayout,
};
use std::{
    alloc::{GlobalAlloc, Layout, System},
    sync::atomic::{AtomicUsize, Ordering},
};

struct PeakTracking;
static CURRENT: AtomicUsize = AtomicUsize::new(0);
static PEAK: AtomicUsize = AtomicUsize::new(0);

unsafe impl GlobalAlloc for PeakTracking {
    unsafe fn alloc(&self, layout: Layout) -> *mut u8 {
        let pointer = unsafe { System.alloc(layout) };
        if !pointer.is_null() {
            let now = CURRENT.fetch_add(layout.size(), Ordering::Relaxed) + layout.size();
            PEAK.fetch_max(now, Ordering::Relaxed);
        }
        pointer
    }
    unsafe fn dealloc(&self, pointer: *mut u8, layout: Layout) {
        unsafe { System.dealloc(pointer, layout) };
        CURRENT.fetch_sub(layout.size(), Ordering::Relaxed);
    }
}

#[global_allocator]
static ALLOCATOR: PeakTracking = PeakTracking;

const AUDIO: &[u8] = include_bytes!("../../../tests/fixtures/audio/mono-24000-48k-info.mp3");

#[test]
fn single_file_export_streams_chapters_instead_of_buffering_the_book() {
    let root = tempfile::tempdir().unwrap();
    let chapter_source = root.path().join("source.mp3");
    std::fs::write(&chapter_source, AUDIO.repeat(8)).unwrap();
    finalize_mp3(&chapter_source).unwrap();
    let chapter_bytes = std::fs::metadata(&chapter_source).unwrap().len() as usize;
    let chapters: Vec<_> = (0..200)
        .map(|index| {
            let path = root.path().join(format!("{index:04}.mp3"));
            std::fs::copy(&chapter_source, &path).unwrap();
            ExportChapter {
                title: format!("Chapter {index}"),
                path,
            }
        })
        .collect();
    let book_bytes = chapter_bytes * chapters.len();
    let destination = root.path().join("export");
    let baseline = CURRENT.load(Ordering::Relaxed);
    PEAK.store(baseline, Ordering::Relaxed);
    let files = export_mp3(
        &destination,
        &ExportBook {
            title: "Streamed book",
            author: Some("Author"),
            cover: None,
        },
        &chapters,
        ExportLayout::SingleFile,
        ExportFormat::Mp3,
    )
    .unwrap();
    let peak = PEAK.load(Ordering::Relaxed) - baseline;
    assert_eq!(files.len(), 1);
    assert!(std::fs::metadata(&files[0]).unwrap().len() as usize > book_bytes / 2);
    assert!(
        peak < book_bytes / 2,
        "exporting a {book_bytes}-byte book peaked at {peak} heap bytes"
    );
}
