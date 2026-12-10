import Foundation
import Darwin

protocol EmbeddedConverter { func openBook(at url: URL) throws -> EmbeddedBook }
struct EmbeddedBook { let metadataJSON: Data }

/// What Rust asks a client to draw for a book without a cover.
struct FilenameCover: Decodable, Equatable {
    let label: String
    let backgroundRgb: [UInt8]
}

/// Loads and invokes the stable C ABI only when the bundled dylib is present.
final class ConverterFFIAdapter: EmbeddedConverter {
    /// Rust sessions opened per source path; every open parses the book (test seam for the one-parse contract).
    static let sessionOpens = PathCounter()
    /// Adapters constructed from the default bundle search (each probes bundles and `dlopen`s); test seam for the
    /// load-once contract of `shared`.
    static let defaultLoads = LoadCounter()
    /// The process-wide adapter: the library is probed, opened and its symbols bound once. It is immutable after
    /// `init` (every function pointer is bound there), so it is safe to call from any thread. Tests that need another
    /// library build their own with `init(libraryURL:)`.
    static let shared = ConverterFFIAdapter()
    private var setPlatformTts: ConverterSetPlatformTts?
    private var chapterNamesUpdate: (@convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?, UnsafePointer<CChar>?)
        -> UnsafeMutablePointer<CChar>?)?
    private var libraryMetadata: (@convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?)?
    private var filenameCoverJSON: (@convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?)?
    private var pdfImagePagesJSON: (@convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?)?
    private var pdfOcrPageSet: (@convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?,
        UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?)?
    private var pdfOcrPageWordsSet: (@convention(c) (UnsafePointer<CChar>?, UnsafePointer<CChar>?,
        UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?)?
    private var speechAlignment: (@convention(c) (UnsafePointer<UInt8>?, Int) -> UnsafeMutablePointer<CChar>?)?
    private var chunkAnchor: (@convention(c) (UnsafePointer<UInt8>?, Int) -> UnsafeMutablePointer<CChar>?)?
    private var narrationTimeline: (@convention(c) (UnsafePointer<UInt8>?, Int) -> UnsafeMutablePointer<CChar>?)?
    private var exportMP3JSON: (@convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?)?
    private var pdfReadingMap: (@convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?)?
    private var conversionQueue: (@convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?)?
    private var libraryRecentOrder: (@convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?)?
    private var resumeRewind: (@convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?)?
    private var resumeRewindOptions: (@convention(c) () -> UnsafeMutablePointer<CChar>?)?
    private var resumeRestoreTarget: (@convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?)?
    private var autoStart: (@convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?)?
    private var autoStartOptions: (@convention(c) () -> UnsafeMutablePointer<CChar>?)?
    private var readingPositionDecideSave: (@convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?)?
    private var chapterDurationEstimates: (@convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?)?
    private var sentenceTiming: (@convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?)?
    private var chapterDownloads: (@convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?)?
    private var readerScrollPlan: (@convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?)?
    private var auditionVoice: ConverterVoiceAudition?
    private var prepareAudio: (@convention(c) (UnsafePointer<CChar>?) -> Bool)?
    /// `converter_set_background_cpu_limit_v1`: absent in older libraries (then pacing is simply unavailable).
    private var setBackgroundCPULimitSymbol: (@convention(c) (UInt32) -> Void)?
    private var handle: UnsafeMutableRawPointer?
    private let close: (UnsafeMutableRawPointer?) -> Void
    private let metadata: (UnsafeRawPointer?) -> UnsafeMutablePointer<CChar>?
    /// `converter_session_structure_json`: chapter structure without chapter text; absent in an older library.
    private var structure: ConverterSessionMetadata?
    private let freeString: (UnsafeMutablePointer<CChar>?) -> Void
    private let lastError: () -> UnsafeMutablePointer<CChar>?
    private var modelCatalog = ConverterModelCatalog()
    private var languageModels = ConverterLanguageModels()
    private var _open: ConverterSessionOpen = { _ in nil }
    private var _openPerFile: ConverterSessionOpen?
    private var convertStreamingJobOptionsJSON: ConverterSessionConvertStreamingJobOptionsV1?
    private var jobControlCreate: ConverterJobControlCreate?
    private var jobControlFree: ConverterJobControlFree?
    private var jobControlCancel: ConverterJobControlCancel?
    private var jobControlPrioritize: ConverterJobControlPrioritize?
    private var jobControlWindow: ConverterJobControlWindow?
    private var jobControlWindowContains: ConverterJobControlWindowContains?
    /// Additive (STREAM-SEEK-PRIORITY): absent in an older library, where nothing is ever preempted.
    private var jobControlPreempted: ConverterJobControlWindowContains?
    private var jobControlListeningPosition: ConverterJobControlJSON?
    private var jobControlPlaybackFeedback: ConverterJobControlJSON?
    private var jobControlListeningGeneration: ConverterJobControlGeneration?
    private var validateOptionsJSON: ConverterOptionsValidateV1? = nil
    private var validateSessionOptionsJSON: ConverterOptionsValidateV1? = nil
    private var loadError: String?

    init(bundle: Bundle = .main, libraryURL overrideURL: URL? = nil) {
        if overrideURL == nil { Self.defaultLoads.increment() }
        let productsAppFramework = URL(fileURLWithPath: CommandLine.arguments[0])
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .deletingLastPathComponent()
            .appendingPathComponent("EpubToMp3.app/Contents/Frameworks/libconverter_ffi.dylib")
        let parentBundle = Bundle(url: bundle.bundleURL.deletingLastPathComponent())
        let appBundle = Bundle(url: bundle.bundleURL.deletingLastPathComponent().deletingLastPathComponent())
        let bundles = [bundle, parentBundle, appBundle].compactMap { $0 }
        let configuredPath = ProcessInfo.processInfo.environment["EPUB2MP3_CONVERTER_FFI_DYLIB"]
        let configuredURL = configuredPath.flatMap { path -> URL? in
            guard !path.contains("${"), FileManager.default.fileExists(atPath: path) else { return nil }
            return URL(fileURLWithPath: path)
        }
        let url = overrideURL ?? configuredURL ?? ([productsAppFramework] + bundles.flatMap { candidate -> [URL] in
            let frameworkURLs = [
                candidate.bundleURL.appendingPathComponent("Frameworks/libconverter_ffi.dylib"),
                candidate.bundleURL.appendingPathComponent("Frameworks/converter_ffi.dylib"),
            ]
            return frameworkURLs + [
                candidate.url(forResource: "converter_ffi", withExtension: "dylib"),
                candidate.url(forResource: "libconverter_ffi", withExtension: "dylib"),
            ].compactMap { $0 }
        }).first(where: { FileManager.default.fileExists(atPath: $0.path) })
        guard let url,
              let library = dlopen(url.path, RTLD_NOW | RTLD_LOCAL) else {
            let error = dlerror()
            loadError = error.map { String(cString: $0) } ?? "dylib path not found"
            handle = nil; close = { _ in }; metadata = { _ in nil }; freeString = { _ in }; lastError = { nil }; return
        }
        func symbol<T>(_ name: String, as: T.Type) -> T? { dlsym(library, name).map { unsafeBitCast($0, to: T.self) } }
        guard let open: ConverterSessionOpen = symbol("converter_session_open", as: ConverterSessionOpen.self),
              let meta: ConverterSessionMetadata = symbol("converter_session_metadata_json", as: ConverterSessionMetadata.self),
              let dispose: ConverterSessionFree = symbol("converter_session_free", as: ConverterSessionFree.self),
              let free: ConverterStringFree = symbol("converter_string_free", as: ConverterStringFree.self),
              let error: ConverterLastError = symbol("converter_last_error", as: ConverterLastError.self),
              let defaultEngine: ConverterTtsDefaultEngine = symbol("converter_tts_default_engine", as: ConverterTtsDefaultEngine.self) else {
            loadError = "dylib missing one or more required ABI symbols"
            dlclose(library); handle = nil; close = { _ in }; metadata = { _ in nil }; freeString = { _ in }; lastError = { nil }; return
        }
        handle = library
        libraryMetadata = symbol("converter_book_library_metadata_json_v2", as: (@convention(c) (UnsafePointer<CChar>?)
            -> UnsafeMutablePointer<CChar>?).self)
        chapterNamesUpdate = symbol("converter_chapter_names_update_json_v1", as: (@convention(c) (UnsafePointer<CChar>?,
            UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?).self)
        filenameCoverJSON = symbol("converter_filename_cover_json_v1", as: (@convention(c) (UnsafePointer<CChar>?)
            -> UnsafeMutablePointer<CChar>?).self)
        speechAlignment = symbol("converter_speech_alignment_json_v1", as: (@convention(c) (UnsafePointer<UInt8>?, Int)
            -> UnsafeMutablePointer<CChar>?).self)
        chunkAnchor = symbol("converter_chunk_anchor_json_v1", as: (@convention(c) (UnsafePointer<UInt8>?, Int)
            -> UnsafeMutablePointer<CChar>?).self)
        narrationTimeline = symbol("converter_narration_timeline_json_v1", as: (@convention(c) (UnsafePointer<UInt8>?, Int)
            -> UnsafeMutablePointer<CChar>?).self)
        exportMP3JSON = symbol("converter_export_mp3_json_v1", as: (@convention(c) (UnsafePointer<CChar>?)
            -> UnsafeMutablePointer<CChar>?).self)
        prepareAudio = symbol("converter_audio_prepare_v1", as: (@convention(c) (UnsafePointer<CChar>?) -> Bool).self)
        setBackgroundCPULimitSymbol = symbol("converter_set_background_cpu_limit_v1", as: (@convention(c) (UInt32) -> Void).self)
        pdfReadingMap = symbol("converter_pdf_reading_map_json_v1", as: (@convention(c) (UnsafePointer<CChar>?)
            -> UnsafeMutablePointer<CChar>?).self)
        chapterDownloads = symbol("converter_chapter_downloads_json_v1", as: (@convention(c) (UnsafePointer<CChar>?)
            -> UnsafeMutablePointer<CChar>?).self)
        readerScrollPlan = symbol("converter_reader_scroll_plan_json_v1", as: (@convention(c) (UnsafePointer<CChar>?)
            -> UnsafeMutablePointer<CChar>?).self)
        conversionQueue = symbol("converter_conversion_queue_json_v1", as: (@convention(c) (UnsafePointer<CChar>?)
            -> UnsafeMutablePointer<CChar>?).self)
        libraryRecentOrder = symbol("converter_library_recent_order_json_v1", as: (@convention(c) (UnsafePointer<CChar>?)
            -> UnsafeMutablePointer<CChar>?).self)
        resumeRewind = symbol("converter_playback_resume_rewind_json_v1", as: (@convention(c) (UnsafePointer<CChar>?)
            -> UnsafeMutablePointer<CChar>?).self)
        resumeRestoreTarget = symbol("converter_playback_resume_restore_target_json_v1",
            as: (@convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?).self)
        autoStart = symbol("converter_playback_auto_start_json_v1",
            as: (@convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?).self)
        autoStartOptions = symbol("converter_playback_auto_start_options_json_v1",
                                  as: (@convention(c) () -> UnsafeMutablePointer<CChar>?).self)
        resumeRewindOptions = symbol("converter_playback_resume_rewind_options_json_v1",
                                     as: (@convention(c) () -> UnsafeMutablePointer<CChar>?).self)
        readingPositionDecideSave = symbol("converter_reading_position_decide_save_json_v1",
                                           as: (@convention(c) (UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?).self)
        chapterDurationEstimates = symbol("converter_chapter_duration_estimates_json_v1", as: (@convention(c) (UnsafePointer<CChar>?)
            -> UnsafeMutablePointer<CChar>?).self)
        sentenceTiming = symbol("converter_sentence_timing_json_v1", as: (@convention(c) (UnsafePointer<CChar>?)
            -> UnsafeMutablePointer<CChar>?).self)
        structure = symbol("converter_session_structure_json", as: ConverterSessionMetadata.self)
        close = { value in dispose(value) }
        metadata = { value in meta(value) }
        freeString = free
        lastError = error
        modelCatalog = ConverterModelCatalog(
            available: true, freeString: free, lastError: error,
            catalogJSONV3: symbol("converter_tts_catalog_json_v3", as: ConverterTtsCatalogV3.self),
            catalogProbeJSONV3: symbol("converter_tts_catalog_probe_json_v3", as: ConverterTtsCatalogProbeV3.self),
            catalogManualJSONV3: symbol("converter_tts_catalog_manual_json_v3", as: ConverterTtsCatalogV3.self),
            catalogProbeModelJSONV3: symbol("converter_tts_catalog_probe_model_json_v3", as: ConverterTtsCatalogProbeModelV3.self),
            defaultEngine: defaultEngine,
            selectInstalledReady: symbol("converter_tts_installed_ready_engine", as: ConverterTtsInstalledReadyEngine.self),
            installArtifact: symbol("converter_tts_model_install", as: ConverterTtsModelInstall.self),
            removeModel: symbol("converter_tts_model_remove", as: ConverterTtsModelRemove.self),
            modelMetadata: symbol("converter_tts_model_metadata", as: ConverterTtsModelMetadata.self),
            installManifest: symbol("converter_tts_model_install_manifest", as: ConverterTtsModelInstallManifest.self),
            installCatalogManifest: symbol("converter_tts_model_install_catalog_manifest", as: ConverterTtsModelInstallCatalogManifest.self),
            installOperationCreate: symbol("converter_tts_model_install_operation_create", as: ConverterModelInstallOperationCreate.self),
            installOperationRecover: symbol("converter_tts_model_install_operation_recover", as: ConverterModelInstallOperationRecover.self),
            installOperationPlan: symbol("converter_tts_model_install_operation_plan_json", as: ConverterModelInstallOperationJSON.self),
            installOperationEvent: symbol("converter_tts_model_install_operation_event_json", as: ConverterModelInstallOperationJSON.self),
            installOperationProgress: symbol("converter_tts_model_install_operation_record_progress", as: ConverterModelInstallOperationProgress.self),
            installOperationAccept: symbol("converter_tts_model_install_operation_accept_download", as: ConverterModelInstallOperationAccept.self),
            installOperationPublish: symbol("converter_tts_model_install_operation_publish", as: ConverterModelInstallOperationPublish.self),
            installOperationFail: symbol("converter_tts_model_install_operation_fail", as: ConverterModelInstallOperationFail.self),
            installOperationCancel: symbol("converter_tts_model_install_operation_cancel", as: ConverterModelInstallOperationCancel.self),
            installOperationFree: symbol("converter_tts_model_install_operation_free", as: ConverterModelInstallOperationFree.self)
        )
        languageModels = ConverterLanguageModels(
            catalogLanguagesJSON: symbol("converter_tts_catalog_languages_json_v1", as: ConverterTtsCatalogLanguagesV1.self),
            resolveJSON: symbol("converter_tts_resolve_language_model_json_v1", as: ConverterTtsResolveLanguageModelV1.self),
            bookLanguageJSON: symbol("converter_book_language_json_v1", as: ConverterBookLanguageV1.self),
            narrationPlanJSON: symbol("converter_book_narration_plan_json_v1", as: ConverterBookNarrationPlanV1.self),
            freeString: free, lastError: error)
        pdfImagePagesJSON = symbol("converter_pdf_image_pages_json_v1", as: (@convention(c) (UnsafePointer<CChar>?)
            -> UnsafeMutablePointer<CChar>?).self)
        pdfOcrPageSet = symbol("converter_pdf_ocr_page_set_json_v1", as: (@convention(c) (UnsafePointer<CChar>?,
            UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?).self)
        pdfOcrPageWordsSet = symbol("converter_pdf_ocr_page_words_set_json_v1", as: (@convention(c) (UnsafePointer<CChar>?,
            UnsafePointer<CChar>?, UnsafePointer<CChar>?) -> UnsafeMutablePointer<CChar>?).self)
        setPlatformTts = symbol("converter_session_set_platform_tts_v1", as: ConverterSetPlatformTts.self)
        _open = open
        _openPerFile = dlsym(library, "converter_session_open_per_file_v1")
            .map { unsafeBitCast($0, to: ConverterSessionOpen.self) }
        auditionVoice = symbol("converter_voice_audition_v1", as: ConverterVoiceAudition.self)
        convertStreamingJobOptionsJSON = symbol("converter_session_convert_streaming_job_options_json_v1", as: ConverterSessionConvertStreamingJobOptionsV1.self)
        jobControlCreate = symbol("converter_job_control_create", as: ConverterJobControlCreate.self)
        jobControlFree = symbol("converter_job_control_free", as: ConverterJobControlFree.self)
        jobControlCancel = symbol("converter_job_control_cancel", as: ConverterJobControlCancel.self)
        jobControlPrioritize = symbol("converter_job_control_prioritize", as: ConverterJobControlPrioritize.self)
        jobControlWindow = symbol("converter_job_control_set_playback_window", as: ConverterJobControlWindow.self)
        jobControlWindowContains = symbol("converter_job_control_chapter_is_in_playback_window", as: ConverterJobControlWindowContains.self)
        jobControlPreempted = symbol("converter_job_control_chapter_is_preempted", as: ConverterJobControlWindowContains.self)
        jobControlListeningPosition = symbol("converter_job_control_set_listening_position_json_v2", as: ConverterJobControlJSON.self)
        jobControlPlaybackFeedback = symbol("converter_job_control_playback_feedback_json_v2", as: ConverterJobControlJSON.self)
        jobControlListeningGeneration = symbol("converter_job_control_listening_generation_v2", as: ConverterJobControlGeneration.self)
        validateOptionsJSON = symbol("converter_conversion_options_validate_json_v1", as: ConverterOptionsValidateV1.self)
        validateSessionOptionsJSON = symbol("converter_conversion_options_validate_json_v2", as: ConverterOptionsValidateV1.self)
    }

    convenience init(libraryURL: URL) {
        self.init(bundle: .main, libraryURL: libraryURL)
    }

    func audition(text: String, options: ConversionOptions, output: URL, control: ConverterPlaybackControl) throws {
        guard let auditionVoice else { throw EmbeddedConverterError.artifactInvalid("Voice audition ABI is unavailable") }
        let json = try options.encodedJSON()
        let accepted = json.withCString { optionsJSON in
            text.withCString { text in output.path.withCString { path in
                auditionVoice(optionsJSON, text, path, control.rawHandle)
            } }
        }
        guard accepted else {
            let error = lastError()
            defer { if let error { freeString(error) } }
            throw EmbeddedConverterError.conversionFailed(error.map { String(cString: $0) } ?? "Voice audition failed")
        }
    }

    /// Completed files only; progressive segments keep their independent headers.
    /// Limits (1...100 percent of one core) or lifts (0) the CPU local synthesis may use in the background.
    /// Returns false when the loaded library predates the symbol.
    @discardableResult
    func setBackgroundCPULimit(percent: UInt32) -> Bool {
        guard let setBackgroundCPULimitSymbol else { return false }
        setBackgroundCPULimitSymbol(percent)
        return true
    }

    func prepareCompletedAudio(at url: URL) throws {
        guard url.isFileURL, url.pathExtension.lowercased() == "mp3" else { return }
        guard let prepareAudio else { throw EmbeddedConverterError.artifactInvalid("Audio preparation ABI is unavailable") }
        let originalBackupPolicy = try url.resourceValues(forKeys: [.isExcludedFromBackupKey]).isExcludedFromBackup
        #if os(iOS)
        let protection = try FileManager.default.attributesOfItem(atPath: url.path)[.protectionKey]
        #endif
        guard url.path.withCString({ prepareAudio($0) }) else {
            let error = lastError()
            defer { if let error { freeString(error) } }
            throw EmbeddedConverterError.conversionFailed(error.map { String(cString: $0) } ?? "Audio preparation failed")
        }
        if let originalBackupPolicy {
            var values = URLResourceValues()
            values.isExcludedFromBackup = originalBackupPolicy
            var mutableURL = url
            try mutableURL.setResourceValues(values)
        }
        #if os(iOS)
        if let protection { try FileManager.default.setAttributes([.protectionKey: protection], ofItemAtPath: url.path) }
        #endif
    }

    func makePlaybackControl() throws -> ConverterPlaybackControl {
        guard let jobControlCreate, let jobControlFree, let jobControlCancel,
              let jobControlPrioritize, let jobControlWindow, let jobControlWindowContains,
              let rawHandle = jobControlCreate() else {
            throw EmbeddedConverterError.artifactInvalid("Loaded converter library lacks streaming control symbols.")
        }
        return ConverterPlaybackControl(
            rawHandle: rawHandle, free: jobControlFree,
            cancel: jobControlCancel, prioritize: jobControlPrioritize,
            setWindow: jobControlWindow,
            windowContains: jobControlWindowContains,
            chapterIsPreempted: jobControlPreempted,
            listeningPosition: jobControlListeningPosition,
            playbackFeedback: jobControlPlaybackFeedback,
            listeningGeneration: jobControlListeningGeneration
        )
    }

    /// 1-based pages that draw content without a text layer; a client OCR reads them.
    func pdfImagePages(at url: URL) throws -> [Int] {
        guard let pdfImagePagesJSON else { throw EmbeddedConverterError.artifactInvalid("PDF OCR ABI is unavailable") }
        struct Response: Decodable { let pages: [Int] }
        return try JSONDecoder().decode(Response.self,
            from: ownedJSON(url.path.withCString { pdfImagePagesJSON($0) })).pages
    }

    /// Rust keeps the text beside the book and reads it on every later open.
    func setPdfOcrText(_ text: String, page: Int, at url: URL) throws {
        guard let pdfOcrPageSet else { throw EmbeddedConverterError.artifactInvalid("PDF OCR ABI is unavailable") }
        _ = try ownedJSON(url.path.withCString { path in
            String(page).withCString { page in text.withCString { pdfOcrPageSet(path, page, $0) } }
        })
    }

    /// Positions for the stored text of a page; new text clears them.
    func setPdfOcrWords(_ words: [PdfOcrPreparer.Word], page: Int, at url: URL) throws {
        guard let pdfOcrPageWordsSet else { throw EmbeddedConverterError.artifactInvalid("PDF OCR ABI is unavailable") }
        let json = String(decoding: try JSONEncoder().encode(words), as: UTF8.self)
        _ = try ownedJSON(url.path.withCString { path in
            String(page).withCString { page in json.withCString { pdfOcrPageWordsSet(path, page, $0) } }
        })
    }

    private func ownedJSON(_ value: UnsafeMutablePointer<CChar>?) throws -> Data {
        guard let value else { throw EmbeddedConverterError.conversionFailed(readError()) }
        defer { freeString(value) }
        return Data(String(cString: value).utf8)
    }

    /// `chapterPerFile` opens the structure reader listening uses: one chapter per EPUB file.
    private func sessionOpener(chapterPerFile: Bool) throws -> ConverterSessionOpen {
        guard chapterPerFile else { return _open }
        guard let _openPerFile else {
            throw EmbeddedConverterError.artifactInvalid("Loaded converter library lacks the per-file session ABI.")
        }
        return _openPerFile
    }

    private static func openCounted(_ open: ConverterSessionOpen, _ url: URL) -> UnsafeMutableRawPointer? {
        sessionOpens.record(url)
        return open(url.path)
    }

    /// Opens (and so parses) the book once. Pass the session to `convertBook` to convert without parsing again.
    func openSession(at url: URL, chapterPerFile: Bool) throws -> ConverterBookSession {
        guard handle != nil else {
            throw EmbeddedConverterError.artifactInvalid("Converter dylib could not be loaded: \(loadError ?? "unknown dlopen error")")
        }
        let open = try sessionOpener(chapterPerFile: chapterPerFile)
        guard let pointer = Self.openCounted(open, url) else { throw EmbeddedConverterError.conversionFailed(readError()) }
        return ConverterBookSession(url: url, chapterPerFile: chapterPerFile, pointer: pointer, close: close,
                                    readStructure: { [self] in try structureJSON(of: $0) })
    }

    private func structureJSON(of session: UnsafeMutableRawPointer) throws -> Data {
        guard let value = structure.map({ $0(session) }) ?? metadata(session) else {
            throw EmbeddedConverterError.conversionFailed(readError())
        }
        defer { freeString(value) }
        guard let json = String(validatingCString: value) else { throw EmbeddedConverterError.conversionFailed(readError()) }
        return Data(json.utf8)
    }

    func openBook(at url: URL) throws -> EmbeddedBook {
        try openBook(at: url, chapterPerFile: false)
    }

    func openBook(at url: URL, chapterPerFile: Bool) throws -> EmbeddedBook {
        let book = try openSession(at: url, chapterPerFile: chapterPerFile)
        guard let value = metadata(book.pointer) else { throw EmbeddedConverterError.conversionFailed(readError()) }
        defer { freeString(value) }
        guard let json = String(validatingCString: value) else { throw EmbeddedConverterError.conversionFailed(readError()) }
        return EmbeddedBook(metadataJSON: Data(json.utf8))
    }

    /// Converts an EPUB through the bundled Rust ABI and returns its manifest.
    /// Chapter bounds are inclusive; (-1, -1) means all, and (start, -1) means to the end.
    func convertBook(
        at url: URL,
        outputDirectory: URL,
        jobID: String,
        chapterStart: Int32 = -1,
        chapterEnd: Int32 = -1,
        options: ConversionOptions? = nil,
        chapterPerFile: Bool = false,
        session openedSession: ConverterBookSession? = nil,
        playbackControl: ConverterPlaybackControl? = nil,
        onProgress: (@Sendable (Data) -> Void)? = nil,
        onChapterCompleted: (@Sendable (Data) -> Void)? = nil,
        onAudioChunk: (@Sendable (Int, Int, Data) -> Bool)? = nil
    ) throws -> Data {
        try validateConversionSupport(options: options)
        let optionsJSON = try (options ?? ConversionOptions()).encodedJSON()
        let book = try openedSession ?? openSession(at: url, chapterPerFile: chapterPerFile)
        defer { withExtendedLifetime(book) {} }
        let session = book.pointer
        let voiceReceipt = PlatformSpeechVoiceReceipt()
        let platformSpeech = PlatformSpeechSynthesizer(onVoiceUsed: { voiceReceipt.record($0) })
        defer { withExtendedLifetime(platformSpeech) {} }
        guard let setPlatformTts,
              setPlatformTts(session, ConverterCallbackBridge.platformTtsCallback,
                             Unmanaged.passUnretained(platformSpeech).toOpaque()) else {
            throw EmbeddedConverterError.artifactInvalid("Loaded converter library lacks platform speech ABI.")
        }
        guard let convertStreamingJobOptionsJSON else {
            throw EmbeddedConverterError.optionsABIUnavailable
        }
        let effectiveControl = try playbackControl ?? makePlaybackControl()
        defer { withExtendedLifetime(effectiveControl) {} }
        let callbackBox = ConversionCallbackReceipt(
            voiceReceipt: voiceReceipt, progressHandler: onProgress, chapterHandler: onChapterCompleted,
            audioChunkHandler: onAudioChunk
        )
        let context = Unmanaged.passRetained(callbackBox).toOpaque()
        defer { Unmanaged<ConversionCallbackReceipt>.fromOpaque(context).release() }
        let result = outputDirectory.path.withCString { outputPointer in
            jobID.withCString { jobPointer in
                optionsJSON.withCString { optionsPointer in
                    convertStreamingJobOptionsJSON(
                        session, outputPointer, jobPointer, optionsPointer,
                        chapterStart, chapterEnd, ConverterCallbackBridge.progressCallback,
                        onChapterCompleted == nil ? nil : ConverterCallbackBridge.chapterCallback,
                        onAudioChunk == nil ? nil : ConverterCallbackBridge.audioChunkCallback,
                        context, effectiveControl.rawHandle
                    )
                }
            }
        }
        guard let value = result else {
            throw EmbeddedConverterError.conversionFailed(readError())
        }
        defer { freeString(value) }
        guard let json = String(validatingCString: value) else {
            throw EmbeddedConverterError.conversionFailed("Rust returned invalid UTF-8 manifest JSON.")
        }
        return voiceReceipt.manifest(Data(json.utf8))
    }

    /// Capability check before book access or output reservation; never discard explicit options.
    func validateConversionSupport(options: ConversionOptions? = nil) throws {
        guard handle != nil, convertStreamingJobOptionsJSON != nil,
              let validateOptionsJSON else {
            throw EmbeddedConverterError.optionsABIUnavailable
        }
        guard setPlatformTts != nil else {
            throw EmbeddedConverterError.artifactInvalid("Loaded converter library lacks platform speech ABI.")
        }
        let options = options ?? ConversionOptions()
        let json = try options.encodedJSON()
        let validator: ConverterOptionsValidateV1
        if options.requiresSessionABI {
            guard let validateSessionOptionsJSON else {
                throw EmbeddedConverterError.artifactInvalid("Loaded converter library lacks version 2 session contracts.")
            }
            validator = validateSessionOptionsJSON
        } else {
            validator = validateOptionsJSON
        }
        guard json.withCString({ validator($0) }) else {
            throw EmbeddedConverterError.conversionFailed(readError())
        }
    }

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

    private func tagJSON(_ tag: Data,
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

    /// Continuous-scroll window/position model, as the JSON of `converter_reader_scroll_plan_json_v1`.
    func readerScrollPlanJSON(request: Data) throws -> Data { try callJSON(readerScrollPlan, request: request) }

    /// Applies chapter download events, as the JSON of `converter_chapter_downloads_json_v1`.
    func chapterDownloadsJSON(request: Data) throws -> Data { try callJSON(chapterDownloads, request: request) }

    /// Applies conversion queue events, as the JSON of `converter_conversion_queue_json_v1`.
    func conversionQueueJSON(request: Data) throws -> Data { try callJSON(conversionQueue, request: request) }

    /// The library's recent order and read dates, as the JSON of `converter_library_recent_order_json_v1`.
    func libraryRecentOrderJSON(request: Data) throws -> Data { try callJSON(libraryRecentOrder, request: request) }

    /// The rewind when a book resumes after a pause, as the JSON of `converter_playback_resume_rewind_json_v1`.
    func playbackResumeRewindJSON(request: Data) throws -> Data { try callJSON(resumeRewind, request: request) }

    /// Where a rebuilt queue opens after a relaunch, as the JSON of `converter_playback_resume_restore_target_json_v1`.
    func playbackResumeRestoreTargetJSON(request: Data) throws -> Data {
        try callJSON(resumeRestoreTarget, request: request)
    }

    /// Whether a reopened book starts by itself, as the JSON of `converter_playback_auto_start_json_v1`.
    func playbackAutoStartJSON(request: Data) throws -> Data { try callJSON(autoStart, request: request) }

    /// The "resume playback when the app opens" default, as the JSON of `converter_playback_auto_start_options_json_v1`.
    func playbackAutoStartOptionsJSON() throws -> Data {
        guard let autoStartOptions else { throw EmbeddedConverterError.artifactUnavailable }
        guard let result = autoStartOptions() else { throw EmbeddedConverterError.conversionFailed(readError()) }
        defer { freeString(result) }
        return Data(String(cString: result).utf8)
    }

    /// Whether a reading position may be written, as the JSON of `converter_reading_position_decide_save_json_v1`.
    func readingPositionDecideSaveJSON(request: Data) throws -> Data { try callJSON(readingPositionDecideSave, request: request) }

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
    private func callJSON(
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

    /// Writes MP3 files for a finished book and returns them in chapter order.
    func exportMP3(request: String) throws -> [URL] {
        guard let export = exportMP3JSON else { throw EmbeddedConverterError.artifactUnavailable }
        guard let result = request.withCString({ export($0) }) else {
            throw EmbeddedConverterError.conversionFailed(readError())
        }
        defer { freeString(result) }
        struct Exported: Decodable { let files: [String] }
        return try JSONDecoder().decode(Exported.self, from: Data(String(cString: result).utf8))
            .files.map { URL(fileURLWithPath: $0) }
    }

    func ttsCatalog() throws -> TtsCatalog { try modelCatalog.ttsCatalog() }
    func catalogLanguages(platform: String, androidAPI: UInt32 = 0) throws -> [CatalogLanguage] {
        try languageModels.catalogLanguages(platform: platform, androidAPI: androidAPI)
    }
    func resolveLanguageModel(_ request: LanguageModelResolutionRequest) throws -> LanguageModelResolution {
        try languageModels.resolve(request)
    }
    /// Blocking: call off the main actor.
    func bookLanguage(at url: URL) throws -> BookLanguageAnalysis { try languageModels.bookLanguage(at: url) }
    func narrationPlan(bookLanguageJSON: Data, inputs: NarrationPlanInputs) throws -> NarrationPlan {
        try languageModels.narrationPlan(bookLanguageJSON: bookLanguageJSON, inputs: inputs)
    }
    func speechModelSnapshot(target: SpeechModelLibraryTarget, probeRuntime: Bool = false) throws -> SpeechModelSnapshot {
        try modelCatalog.speechModelSnapshot(target: target, probeRuntime: probeRuntime)
    }

    func manualSpeechModelSnapshot(target: SpeechModelLibraryTarget) throws -> SpeechModelSnapshot {
        try modelCatalog.manualSpeechModelSnapshot(target: target)
    }

    func probeSpeechModel(modelID: String, target: SpeechModelLibraryTarget) throws -> SpeechModelSnapshot {
        try modelCatalog.probeSpeechModel(modelID: modelID, target: target)
    }

    func ttsDefaultEngine(language: String, platform: String, androidAPI: UInt32 = 0) throws -> String {
        try modelCatalog.ttsDefaultEngine(language: language, platform: platform, androidAPI: androidAPI)
    }

    func ttsInstalledReadyEngine(language: String, platform: String, installedModelIDsJSON: String, readyModelIDsJSON: String, androidAPI: UInt32 = 0) throws -> String {
        try modelCatalog.ttsInstalledReadyEngine(language: language, platform: platform,
            installedModelIDsJSON: installedModelIDsJSON, readyModelIDsJSON: readyModelIDsJSON, androidAPI: androidAPI)
    }

    func installTtsModel(modelID: String, url: String, sha256: String, root: String) throws -> URL {
        try modelCatalog.installTtsModel(modelID: modelID, url: url, sha256: sha256, root: root)
    }

    func installTtsModelManifest(modelID: String, artifactsJSON: String, root: String) throws -> URL {
        try modelCatalog.installTtsModelManifest(modelID: modelID, artifactsJSON: artifactsJSON, root: root)
    }

    func installTtsModelFromCatalog(modelID: String, root: String) throws -> URL {
        try modelCatalog.installTtsModelFromCatalog(modelID: modelID, root: root)
    }

    func makeModelInstallOperation(
        modelID: String,
        root: URL,
        availableBytes: UInt64
    ) throws -> ConverterModelInstallOperation {
        try modelCatalog.makeInstallOperation(
            modelID: modelID,
            root: root,
            availableBytes: availableBytes
        )
    }

    func recoverModelInstallOperation(
        modelID: String,
        root: URL,
        availableBytes: UInt64
    ) throws -> ConverterModelInstallOperation? {
        try modelCatalog.recoverInstallOperation(
            modelID: modelID,
            root: root,
            availableBytes: availableBytes
        )
    }

    func removeTtsModel(modelID: String, root: String) throws {
        try modelCatalog.removeTtsModel(modelID: modelID, root: root)
    }

    func ttsModelMetadata(modelID: String, root: String) throws -> Data? {
        try modelCatalog.ttsModelMetadata(modelID: modelID, root: root)
    }

    private func readError() -> String {
        guard let value = lastError() else { return "unknown converter-ffi error" }
        defer { freeString(value) }
        guard let text = String(validatingCString: value) else { return "unknown converter-ffi error" }
        return text
    }
}

/// Thread-safe event counter for load-once test seams.
final class LoadCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0

    func increment() { lock.lock(); value += 1; lock.unlock() }

    var count: Int { lock.lock(); defer { lock.unlock() }; return value }
}
