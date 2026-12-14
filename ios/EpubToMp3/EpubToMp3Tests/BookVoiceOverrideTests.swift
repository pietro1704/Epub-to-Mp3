import XCTest
@testable import EpubToMp3

/// A4: a voice picked in the reader belongs to that book; it never rewrites the global or per-language choices.
@MainActor
final class BookVoiceOverrideTests: XCTestCase {
    private let faber = TtsSelection(engine: "piper", modelID: "pt_BR-faber-medium", voice: nil)
    private let cadu = TtsSelection(engine: "piper", modelID: "pt_BR-cadu-medium", voice: nil)

    func testAReaderPickRestartsWithTheVoiceAndLeavesTheGlobalAndLanguageChoicesAlone() throws {
        let suite = "book-voice-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.selectPrimaryNarration(faber)
        let book = BookEntity(id: suite, title: "Book", bookmark: Data([1]), displayFilename: "book.epub", addedAt: Date())
        var restarted: [String?] = []
        let request = ReaderVoicePickerRequest(settings: settings, library: LibraryStore(defaults: defaults),
            player: AudioPlayer(),
            currentContext: { .init(book: book, startingPosition: .init(chapter: 0, pageRatio: 0, seek: nil, autoplay: true)) },
            restart: { _, options in restarted.append(options.ttsPreferences?.primary.modelID) })
        let picker = try XCTUnwrap(request.picker())
        let content = ReaderModelSwitch.content(language: "pt", rows: [], picker: picker)

        content.choose(cadu, settings: settings)

        XCTAssertEqual(restarted, [cadu.modelID], "Playback restarts at once with the picked voice")
        XCTAssertEqual(settings.primaryTtsSelection, faber, "The global primary is not rewritten")
        XCTAssertNil(settings.languageModelChoices["pt"], "The language's voice is not rewritten")
        XCTAssertEqual(try XCTUnwrap(request.picker()).selection, cadu, "The book keeps the picked voice")
    }

    func testPunctuationPickedInTheReaderBelongsToThatBookAndReachesConversion() async throws {
        let suite = "book-punctuation-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let book = BookEntity(id: suite, title: "Book", bookmark: Data([1]), displayFilename: "book.epub", addedAt: Date())
        let request = ReaderVoicePickerRequest(settings: settings, library: LibraryStore(defaults: defaults),
            player: AudioPlayer(),
            currentContext: { .init(book: book, startingPosition: .init(chapter: 0, pageRatio: 0, seek: nil, autoplay: true)) },
            restart: { _, _ in })
        XCTAssertEqual(request.punctuationChoices().map(\.isOn), [true, true, false, false],
                       "A new book starts with the default: quotes and parentheses only")

        for index in [0, 2] { await request.toggle(request.punctuationChoices()[index]) }

        XCTAssertEqual(request.punctuationChoices().map(\.isOn), [false, true, true, false])
        var options = ConversionOptions()
        options.ttsPreferences = settings.ttsPreferences
        let sent = settings.bookPunctuation.applying(to: options, bookID: book.id)
        XCTAssertEqual(sent.ttsPreferences?.punctuationNarration,
                       PunctuationNarration(quotes: false, parentheses: true, dashes: true, colons: false))
        let json = try JSONEncoder().encode(try XCTUnwrap(sent.ttsPreferences?.punctuationNarration))
        XCTAssertEqual(try JSONDecoder().decode([String: Bool].self, from: json),
                       ["quotes": false, "parentheses": true, "dashes": true], "Colons off is left out, as in Rust")
        XCTAssertNil(settings.bookPunctuation.applying(to: options, bookID: "another").ttsPreferences?.punctuationNarration,
                     "Other books keep the default")
    }

    /// PUNCTUATION-CHANGE-REUSES-OLD-AUDIO: audio already loaded but paused has no running job, yet it was
    /// synthesized without the new punctuation and must be synthesized again, not replayed.
    func testPunctuationToggledOverPausedAudioSynthesizesItAgain() async throws {
        let suite = "book-punctuation-paused-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        let book = BookEntity(id: suite, title: "Book", bookmark: Data([1]), displayFilename: "book.epub", addedAt: Date())
        var restarted: [ConversionOptions] = []
        let request = ReaderVoicePickerRequest(
            settings: settings, library: LibraryStore(defaults: defaults), player: AudioPlayer(),
            currentContext: { .init(book: book, startingPosition: .init(chapter: 0, pageRatio: 0, seek: nil, autoplay: false)) },
            restart: { _, options in restarted.append(options) })

        await request.toggle(request.punctuationChoices()[2])

        XCTAssertEqual(restarted.count, 1, "The paused audio is synthesized again")
        XCTAssertEqual(restarted.first?.forceReprocess, true)
    }

    func testBookPunctuationReachesAJobThatCarriesNoSpeechPreferences() throws {
        let suite = "book-punctuation-bare-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let punctuation = BookPunctuation(defaults: defaults)
        punctuation.set(\.dashes, true, bookID: suite)
        punctuation.set(\.colons, true, bookID: suite)
        var options = ConversionOptions()
        options.engine = "piper"
        options.modelID = cadu.modelID

        let sent = try XCTUnwrap(punctuation.applying(to: options, bookID: suite).ttsPreferences)

        XCTAssertEqual(sent.punctuationNarration?.dashes, true)
        XCTAssertEqual(sent.punctuationNarration?.colons, true)
        XCTAssertEqual(sent.primary, cadu, "The job keeps its own voice")
        XCTAssertFalse(sent.allowOnlineFallback, "Online consent is never invented")
    }

    func testPlaybackAsksRustWithTheBookVoiceAndAppliesItWithoutALanguage() async throws {
        let suite = "book-voice-playback-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.selectPrimaryNarration(faber)
        settings.bookVoices.set(cadu, bookID: suite)
        let book = BookEntity(id: suite, title: "Book", bookmark: Data([1]), displayFilename: "book.epub", addedAt: Date())
        var asked: [TtsSelection?] = []
        func dependencies(language: String?) -> LanguageModelPlayback.Dependencies {
            .init(bookLanguage: { _ in language }, resolve: { request in
                      asked.append(request.bookVoice)
                      return LanguageModelResolution(bookLanguage: request.bookLanguage, status: .selected,
                          selection: request.bookVoice, source: .bookVoice, reasons: [], missing: nil)
                  }, installedModelIDs: { [] }, systemVoiceLanguages: { [] })
        }
        for language in ["pt", nil] {
            let outcome = await LanguageModelPlayback.outcome(for: book, settings: settings, hasExplicitSelection: false,
                                                              dependencies: dependencies(language: language))
            guard case let .use(preferences) = outcome else { return XCTFail("\(outcome)") }
            XCTAssertEqual(preferences.primary, cadu)
        }
        XCTAssertEqual(asked, [cadu])
    }

    func testGoingBackToTheDefaultDropsTheBookVoiceAndRestarts() async throws {
        let suite = "book-voice-default-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.selectPrimaryNarration(faber)
        let book = BookEntity(id: suite, title: "Book", bookmark: Data([1]), displayFilename: "book.epub", addedAt: Date())
        var restarted: [String?] = []
        var request = ReaderVoicePickerRequest(settings: settings, library: LibraryStore(defaults: defaults),
            player: AudioPlayer(),
            currentContext: { .init(book: book, startingPosition: .init(chapter: 0, pageRatio: 0, seek: nil, autoplay: true)) },
            restart: { _, options in restarted.append(options.ttsPreferences?.primary.modelID) })
        request.dependencies = .init(bookLanguage: { _ in nil }, resolve: { _ in throw EmbeddedConverterError.artifactUnavailable },
                                     installedModelIDs: { [] }, systemVoiceLanguages: { [] })
        XCTAssertNil(try XCTUnwrap(request.picker()).useDefault, "Nothing to go back from")
        settings.bookVoices.set(cadu, bookID: suite)

        let useDefault = try XCTUnwrap(try XCTUnwrap(request.picker()).useDefault)
        await useDefault()

        XCTAssertNil(settings.bookVoices.voice(bookID: suite))
        XCTAssertEqual(restarted, [faber.modelID])
    }

    /// Before listening, the menu marks what the book's language would play (Rust), not the global primary voice.
    func testTheMenuMarksTheLanguageDefaultBeforeListening() async throws {
        ReaderModelSwitch.resetCachesForTesting()
        let suite = "book-voice-menu-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite); ReaderModelSwitch.resetCachesForTesting() }
        let settings = AppSettings(defaults: defaults)
        settings.selectPrimaryNarration(faber)
        let book = BookEntity(id: suite, title: "Book", bookmark: Data([1]), displayFilename: "book.epub", addedAt: Date())
        let english = TtsSelection(engine: "piper", modelID: "en_US-lessac-medium", voice: nil)
        var request = ReaderVoicePickerRequest(settings: settings, library: LibraryStore(defaults: defaults),
            player: AudioPlayer(), currentContext: { .init(book: book) }, restart: { _, _ in })
        request.dependencies = .init(bookLanguage: { _ in "en" }, resolve: { resolution in
            LanguageModelResolution(bookLanguage: resolution.bookLanguage, status: .selected,
                selection: english, source: .bookVoice, reasons: [], missing: nil)
        }, installedModelIDs: { [] }, systemVoiceLanguages: { ["en"] })

        let menu = await ReaderModelSwitch.content(picker: try XCTUnwrap(request.picker()), request: request,
            source: ModelsByLanguageModelTests.FakeSource(), systemVoiceLanguages: { ["en"] }, languageOf: { _ in "en" })

        let marked = try XCTUnwrap(menu).choices.filter(\.selected).map(\.selection)
        XCTAssertEqual(marked, [english])
        // The global primary is then a real choice for this book, not the one already marked.
        menu?.choose(faber, settings: settings)
        XCTAssertEqual(settings.bookVoices.voice(bookID: suite), faber)
    }
}
