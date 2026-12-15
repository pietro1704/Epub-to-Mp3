import Foundation

extension ConverterFFIAdapter {
    /// Title, author, language and cover of an EPUB as JSON, or nil when it cannot be read.
    func libraryMetadataJSON(at url: URL) -> Data? {
        guard let read = libraryMetadata, let result = url.path.withCString({ read($0) }) else { return nil }
        defer { freeString(result) }
        return Data(String(cString: result).utf8)
    }

    /// Reads (`index == nil`), sets or resets (`name == nil`) a chapter name override.
    func chapterNames(at file: URL, index: String?, name: String?) throws -> [Int: String] {
        guard let update = chapterNamesUpdate else { throw EmbeddedConverterError.artifactUnavailable }
        func optional<T>(_ value: String?, _ body: (UnsafePointer<CChar>?) -> T) -> T {
            value.map { $0.withCString(body) } ?? body(nil)
        }
        let result = file.path.withCString { path in
            optional(index) { index in optional(name) { update(path, index, $0) } }
        }
        guard let result else { throw EmbeddedConverterError.conversionFailed(readError()) }
        defer { freeString(result) }
        struct Overrides: Decodable { let names: [String: String] }
        let overrides = try JSONDecoder().decode(Overrides.self, from: Data(String(cString: result).utf8))
        return Dictionary(uniqueKeysWithValues: overrides.names.compactMap { key, value in
            Int(key).map { ($0, value) }
        })
    }

    /// The validated word timing of a whole ID3 tag as a JSON array, or nil when there is none.
    func speechAlignmentJSON(tag: Data) -> Data? { tagJSON(tag, read: speechAlignment) }

    /// The text anchor of a streamed chunk's ID3 tag as a JSON object, or nil when there is none.
    func chunkAnchorJSON(tag: Data) -> Data? { tagJSON(tag, read: chunkAnchor) }

    /// Which text each stretch of a chapter file speaks; nil for audio made before the timeline existed.
    func narrationTimelineJSON(tag: Data) -> Data? { tagJSON(tag, read: narrationTimeline) }

    func tagJSON(_ tag: Data,
        read: (@convention(c) (UnsafePointer<UInt8>?, Int) -> UnsafeMutablePointer<CChar>?)?) -> Data? {
        guard let read else { return nil }
        guard let result = tag.withUnsafeBytes({ read($0.bindMemory(to: UInt8.self).baseAddress, $0.count) }) else {
            return nil
        }
        defer { freeString(result) }
        return Data(String(cString: result).utf8)
    }

    func filenameCover(for fileName: String) throws -> FilenameCover {
        guard let cover = filenameCoverJSON else { throw EmbeddedConverterError.artifactUnavailable }
        guard let result = fileName.withCString({ cover($0) }) else {
            throw EmbeddedConverterError.conversionFailed(readError())
        }
        defer { freeString(result) }
        return try JSONDecoder().decode(FilenameCover.self, from: Data(String(cString: result).utf8))
    }

    /// Where each PDF page sits in the narration, as the JSON of `converter_pdf_reading_map_json_v1`.
    func pdfReadingMapJSON(request: Data) throws -> Data { try callJSON(pdfReadingMap, request: request) }

    /// The reader projection of the EPUB at `path`, as the JSON of `converter_reader_book_json_v1`.
    func readerBookJSON(path: String) throws -> Data { try callJSON(readerBook, request: Data(path.utf8)) }

    /// Continuous-scroll window/position model, as the JSON of `converter_reader_scroll_plan_json_v1`.
    func readerScrollPlanJSON(request: Data) throws -> Data { try callJSON(readerScrollPlan, request: request) }

    /// Parses and formats conversion ranges using the book's chapter numbers.
    func chapterRangeJSON(request: Data) throws -> Data { try callJSON(chapterRange, request: request) }
    func conversionChapterProgressJSON(request: Data) throws -> Data {
        try callJSON(conversionChapterProgress, request: request)
    }

    /// Applies chapter download events, as the JSON of `converter_chapter_downloads_json_v1`.
    func chapterDownloadsJSON(request: Data) throws -> Data { try callJSON(chapterDownloads, request: request) }

    /// A Contents row's kept-audio state, as the JSON of `converter_chapter_download_state_json_v1`.
    func chapterDownloadStateJSON(request: Data) throws -> Data { try callJSON(chapterDownloadState, request: request) }

    /// Applies conversion queue events, as the JSON of `converter_conversion_queue_json_v1`.
    func conversionQueueJSON(request: Data) throws -> Data { try callJSON(conversionQueue, request: request) }

    /// The library's recent order and read dates, as the JSON of `converter_library_recent_order_json_v1`.
    func libraryRecentOrderJSON(request: Data) throws -> Data { try callJSON(libraryRecentOrder, request: request) }

    /// A book's backup exclusion, as the JSON of `converter_library_book_backup_exclusion_json_v1`.
    func libraryBookBackupExclusionJSON(request: Data) throws -> Data {
        try callJSON(libraryBookBackupExclusion, request: request)
    }

    /// The rewind when a book resumes after a pause, as the JSON of `converter_playback_resume_rewind_json_v1`.
    func playbackResumeRewindJSON(request: Data) throws -> Data { try callJSON(resumeRewind, request: request) }

    /// Where a rebuilt queue opens after a relaunch, as the JSON of `converter_playback_resume_restore_target_json_v1`.
    func playbackResumeRestoreTargetJSON(request: Data) throws -> Data {
        try callJSON(resumeRestoreTarget, request: request)
    }

    /// The narrated contents entry, as the JSON of `converter_now_playing_leaf_json_v1`.
    func nowPlayingLeafJSON(request: Data) throws -> Data { try callJSON(nowPlayingLeaf, request: request) }

    /// Whether a reopened book starts by itself, as the JSON of `converter_playback_auto_start_json_v1`.
    func playbackAutoStartJSON(request: Data) throws -> Data { try callJSON(autoStart, request: request) }

    /// The "resume playback when the app opens" default, as the JSON of `converter_playback_auto_start_options_json_v1`.
    func playbackAutoStartOptionsJSON() throws -> Data {
        guard let autoStartOptions else { throw EmbeddedConverterError.artifactUnavailable }
        guard let result = autoStartOptions() else { throw EmbeddedConverterError.conversionFailed(readError()) }
        defer { freeString(result) }
        return Data(String(cString: result).utf8)
    }

    /// Whether the screen must be held awake, as the JSON of `converter_keep_screen_on_json_v1`.
    func keepScreenOnJSON(request: Data) throws -> Data { try callJSON(keepScreenOn, request: request) }

    /// What a Play tap does, as the JSON of `converter_play_tap_json_v1`.
    func playTapJSON(request: Data) throws -> Data { try callJSON(playTap, request: request) }

    /// Whether a book is the one playing, as the JSON of `converter_playing_book_json_v1`.
    func playingBookJSON(request: Data) throws -> Data { try callJSON(playingBook, request: request) }

    /// Whether a reading position may be written, as the JSON of `converter_reading_position_decide_save_json_v1`.
    func readingPositionDecideSaveJSON(request: Data) throws -> Data { try callJSON(readingPositionDecideSave, request: request) }
    func readingPositionOpeningTargetJSON(request: Data) throws -> Data { try callJSON(readingPositionOpeningTarget, request: request) }

    /// Which speed a book plays at, as the JSON of `converter_playback_speed_read_json_v1`.
    func playbackSpeedReadJSON(request: Data) throws -> Data { try callJSON(playbackSpeedRead, request: request) }

    /// A book's own speed in its position record, as the JSON of `converter_playback_speed_write_json_v1`.
    func playbackSpeedWriteJSON(request: Data) throws -> Data { try callJSON(playbackSpeedWrite, request: request) }

    /// The resume rewind choices and defaults, as the JSON of `converter_playback_resume_rewind_options_json_v1`.
    func playbackResumeRewindOptionsJSON() throws -> Data {
        guard let resumeRewindOptions else { throw EmbeddedConverterError.artifactUnavailable }
        guard let result = resumeRewindOptions() else { throw EmbeddedConverterError.conversionFailed(readError()) }
        defer { freeString(result) }
        return Data(String(cString: result).utf8)
    }

    /// Pre-synthesis chapter duration estimates, as the JSON of `converter_chapter_duration_estimates_json_v1`.
    func chapterDurationEstimatesJSON(request: Data) throws -> Data {
        try callJSON(chapterDurationEstimates, request: request)
    }

    /// A chapter's reader sentences and their timing, as the JSON of `converter_sentence_timing_json_v1`.
    func sentenceTimingJSON(request: Data) throws -> Data {
        try callJSON(sentenceTiming, request: request)
    }
    func callJSON(
        _ symbol: (@convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?)?,
        request: Data
    ) throws -> Data {
        guard let symbol else { throw EmbeddedConverterError.artifactUnavailable }
        guard let result = String(decoding: request, as: UTF8.self).withCString({ symbol($0) }) else {
            throw EmbeddedConverterError.conversionFailed(readError())
        }
        defer { freeString(result) }
        return Data(String(cString: result).utf8)
    }
}
