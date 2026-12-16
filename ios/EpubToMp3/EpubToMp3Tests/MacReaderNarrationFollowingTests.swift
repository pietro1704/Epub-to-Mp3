#if os(macOS)
import AppKit
import PDFKit
import XCTest
@testable import EpubToMp3

/// READER-FOLLOW-NARRATION-MAC on the real AppKit reader surfaces: the viewport follows the narration forward and
/// backward, a manual scroll or page change stops it, and an explicit narration action (seek) resumes it.
@MainActor
final class MacReaderNarrationFollowingTests: XCTestCase {
    private let defaultsKeys = [ReaderSessionState.currentlyReadingBookIDKey, AudioPlayer.readerCurrentChapterIndexDefaultsKey,
                                AudioPlayer.currentBookIDDefaultsKey]
    private var savedDefaults: [Any?] = []

    override func setUp() {
        savedDefaults = defaultsKeys.map { UserDefaults.standard.object(forKey: $0) }
    }

    override func tearDown() {
        for (key, value) in zip(defaultsKeys, savedDefaults) { UserDefaults.standard.set(value, forKey: key) }
    }

    private func narrate(_ player: AudioPlayer, bookID: String, chapter: Int = 1, textOffset: Int) throws {
        UserDefaults.standard.set(bookID, forKey: ReaderSessionState.currentlyReadingBookIDKey)
        UserDefaults.standard.set(chapter - 1, forKey: AudioPlayer.readerCurrentChapterIndexDefaultsKey)
        player.services.navigation.rememberReaderPlaybackAnchor()
        let snapshot = try JSONDecoder().decode(JobSnapshot.self, from: Data("""
            {"jobId":"\(bookID)","state":"finished","chapterIndexBase":1,"chapterProgress":[
                {"index":\(chapter),"status":"completed","downloadUrl":"file:///tmp/follow.mp3","textOffset":\(textOffset)}]}
            """.utf8))
        player.setSnapshot(snapshot)
        player.services.observation.publishCurrentChapter()
        player.playbackPlayingChanged(true)
    }

    /// A whole-file queue reports the snapshot's own chapter number, which is 1-based in legacy manifests.
    func testHighlightFollowsAOneBasedAudiobookOnItsOwnChapterOnly() throws {
        let player = AudioPlayer()
        try narrate(player, bookID: "legacy-base-highlight", chapter: 2, textOffset: 0)
        let reported = try XCTUnwrap(PlaybackResumeStore.sourceChapterIndex(snapshot: player.snapshot,
            playbackChapters: player.snapshot?.chapterProgress ?? [], queueOffset: 0,
            segmentMode: false, segmentChapterIndex: -1))
        let suite = "legacy-base-highlight-\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = AppSettings(defaults: defaults)
        settings.readerAudioTrackingEnabled = true

        func highlighted(readingChapter number: Int) -> NSRange? {
            let chapter = NativeReaderTestHarness.chapter("A synthetic sentence to narrate.",
                                                          index: number, name: "Chapter")
            var painted: NSRange?
            let highlight = ReaderAudioHighlightPresentation(player: player, settings: settings, surface: .init(
                bookID: { "legacy-base-highlight" }, chapter: { chapter }, renderedText: { chapter.text },
                paint: { sentence, _ in painted = sentence }))
            highlight.observe()
            defer { highlight.stop() }
            let item = NSObject()
            player.playbackClock.audioOutput.clear()
            for seconds in [1.0, 2.0] {
                player.playbackClock.audioOutput.sample(item: ObjectIdentifier(item), seconds: seconds,
                    isOutputting: true, position: .init(chapterIndex: reported, seconds: seconds, duration: 10,
                        sentenceID: nil, itemSeconds: seconds, itemDuration: 10))
            }
            return painted
        }

        XCTAssertNotNil(highlighted(readingChapter: 2), "The narrated chapter must be highlighted")
        XCTAssertNil(highlighted(readingChapter: 3), "The next chapter is not being narrated")
    }

    private static func silentWAV(seconds: Int) -> Data {
        let rate: UInt32 = 8_000, length = rate * UInt32(seconds) * 2
        var data = Data()
        func append<T: FixedWidthInteger>(_ value: T) { withUnsafeBytes(of: value.littleEndian) { data.append(contentsOf: $0) } }
        data.append(contentsOf: Array("RIFF".utf8)); append(36 + length)
        data.append(contentsOf: Array("WAVEfmt ".utf8)); append(UInt32(16)); append(UInt16(1)); append(UInt16(1))
        append(rate); append(rate * 2); append(UInt16(2)); append(UInt16(16))
        data.append(contentsOf: Array("data".utf8)); append(length); data.append(Data(count: Int(length)))
        return data
    }

    private func eventually(timeout: Int = 80, _ condition: () -> Bool) async -> Bool {
        for _ in 0..<timeout {
            if condition() { return true }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return condition()
    }

    /// What `NSApp.currentEvent` would say: tests flip it around the moves a person would make.
    private final class UserInput { var active = false }

    @MainActor private struct TextRig {
        let harness: NativeReaderTestHarness
        let following: MacReaderNarrationFollowing
        let input: UserInput
        var clip: NSClipView { harness.composition.contentScrollView.contentView }
        var offset: CGFloat { clip.bounds.origin.y }
        func manualScroll(to y: CGFloat) {
            input.active = true
            defer { input.active = false }
            clip.scroll(to: NSPoint(x: 0, y: y))
            harness.composition.contentScrollView.reflectScrolledClipView(clip)
        }
    }

    private func makeTextRig() throws -> TextRig {
        let chapters: [EbookFulltext.Chapter] = (1...3).map { index in
            NativeReaderTestHarness.chapter("Chapter \(index).\n\n" + String(repeating:
                "Travellers crossed the quiet valley and followed the winding river through the forest.\n\n", count: 90),
                index: index, name: "Chapter \(index)")
        }
        let harness = try NativeReaderTestHarness(chapters: chapters)
        harness.installTeardown(in: self)
        harness.document.hasRestoredInitialPosition = true
        harness.controller.view.layoutSubtreeIfNeeded()
        harness.showChapter(0)
        harness.controller.view.layoutSubtreeIfNeeded()
        let input = UserInput()
        let following = MacReaderNarrationFollowing(
            document: harness.document, composition: harness.composition, player: harness.player,
            settings: harness.settings, showChapterIndex: { [harness] in harness.showChapter($0) },
            isUserInput: { input.active })
        following.observe()
        addTeardownBlock { @MainActor in following.stop() }
        return TextRig(harness: harness, following: following, input: input)
    }

    private final class OutputItem {}

    /// Two advancing samples: the first only arms the cursor, the second confirms audible output.
    /// `reported` is what the queue reports: for the whole-file queue of `narrate`, its 1-based chapter number.
    private func output(_ player: AudioPlayer, item: OutputItem, at seconds: TimeInterval, reported: Int = 0) {
        for time in [seconds, seconds + 0.1] {
            player.playbackClock.audioOutput.sample(item: ObjectIdentifier(item), seconds: time, isOutputting: true,
                position: .init(chapterIndex: reported, seconds: time, duration: 3_000, sentenceID: nil,
                                itemSeconds: time, itemDuration: 3_000))
        }
    }

    /// MAC-NARRATION-HIGHLIGHT: the follow-audio setting had no effect because the Mac reader never highlighted.
    func testTextReaderHighlightsTheNarratedSentenceOnlyWhileFollowAudioIsEnabled() async throws {
        let rig = try makeTextRig()
        let player = rig.harness.player, settings = rig.harness.settings
        let savedTracking = settings.readerAudioTrackingEnabled
        addTeardownBlock { @MainActor in settings.readerAudioTrackingEnabled = savedTracking }
        settings.readerAudioTrackingEnabled = true
        let text = rig.harness.composition.textView
        let manager = try XCTUnwrap(text.layoutManager)
        func isHighlighted(_ location: Int) -> Bool {
            manager.temporaryAttribute(.backgroundColor, atCharacterIndex: location, effectiveRange: nil) != nil
        }
        let item = OutputItem()
        try narrate(player, bookID: rig.harness.id, textOffset: 0)
        var time = 0.1
        let highlighted = await eventually {
            time += 0.2
            output(player, item: item, at: time, reported: 1)
            return isHighlighted(0)
        }
        XCTAssertTrue(highlighted, "The sentence being narrated must be highlighted")
        XCTAssertFalse(isHighlighted(text.string.utf16.count - 3), "Only the narrated passage is highlighted")

        settings.readerAudioTrackingEnabled = false
        let cleared = await eventually {
            time += 0.2
            output(player, item: item, at: time, reported: 1)
            return !isHighlighted(0)
        }
        XCTAssertTrue(cleared, "Turning follow audio off must remove the highlight")
        try await Task.sleep(nanoseconds: 300_000_000)
        output(player, item: item, at: time + 0.2, reported: 1)
        XCTAssertFalse(isHighlighted(0), "No highlight may come back while follow audio is off")

        settings.readerAudioTrackingEnabled = true
        let restored = await eventually {
            time += 0.2
            output(player, item: item, at: time + 0.2, reported: 1)
            return isHighlighted(0)
        }
        XCTAssertTrue(restored)

        rig.following.stop()
        XCTAssertFalse(isHighlighted(0), "Closing the reader must leave no highlight behind")
    }

    /// Pausing keeps the passage marked so the reader shows where narration resumes; a seek drops the old mark.
    func testTextReaderKeepsTheHighlightWhilePausedUntilTheNarrationMoves() async throws {
        let rig = try makeTextRig()
        let player = rig.harness.player, settings = rig.harness.settings
        let savedTracking = settings.readerAudioTrackingEnabled
        addTeardownBlock { @MainActor in settings.readerAudioTrackingEnabled = savedTracking }
        settings.readerAudioTrackingEnabled = true
        let manager = try XCTUnwrap(rig.harness.composition.textView.layoutManager)
        func isHighlighted() -> Bool {
            manager.temporaryAttribute(.backgroundColor, atCharacterIndex: 0, effectiveRange: nil) != nil
        }
        let item = OutputItem()
        try narrate(player, bookID: rig.harness.id, textOffset: 0)
        var time = 0.1
        let highlighted = await eventually {
            time += 0.2
            output(player, item: item, at: time, reported: 1)
            return isHighlighted()
        }
        XCTAssertTrue(highlighted)

        player.pause()
        XCTAssertFalse(player.isPlaying)
        try await Task.sleep(nanoseconds: 1_300_000_000)
        XCTAssertTrue(isHighlighted(), "The paused passage must stay highlighted")

        settings.readerAudioTrackingEnabled = false
        XCTAssertFalse(isHighlighted(), "Turning follow audio off must remove the held highlight")
        settings.readerAudioTrackingEnabled = true

        player.seek(to: 2_000)
        try await Task.sleep(nanoseconds: 500_000_000)
        XCTAssertFalse(isHighlighted(), "After a seek the old passage is no longer where narration resumes")
    }

    func testTextViewportFollowsTheNarrationForwardAndBackward() async throws {
        let rig = try makeTextRig()
        let player = rig.harness.player, id = rig.harness.id
        try narrate(player, bookID: id, textOffset: 0)
        let paired = await eventually { player.readerPairing.isPaired }
        XCTAssertTrue(paired)
        XCTAssertEqual(rig.offset, 0, accuracy: 0.5)

        try narrate(player, bookID: id, textOffset: 6_000)
        let forward = await eventually { rig.offset > 0 && player.readerPairing.isPaired }
        XCTAssertTrue(forward, "The viewport must move to the narrated passage by itself")

        try narrate(player, bookID: id, textOffset: 0)
        let backward = await eventually { rig.offset < 1 && player.readerPairing.isPaired }
        XCTAssertTrue(backward, "Seeking back must move the viewport back")
    }

    func testTextReaderFollowsTheNarrationIntoAnotherChapter() async throws {
        let rig = try makeTextRig()
        try narrate(rig.harness.player, bookID: rig.harness.id, textOffset: 0)
        try narrate(rig.harness.player, bookID: rig.harness.id, chapter: 2, textOffset: 100)
        let moved = await eventually { rig.harness.document.selectedChapter == 1 }
        XCTAssertTrue(moved, "A chapter change in the narration must bring the reader to that chapter")
        XCTAssertTrue(rig.harness.composition.textView.string.hasPrefix("Chapter 2."))
    }

    /// REMOTE-JUMP parity: with auto-scroll off the page stays put, even after a seek; "Go to reading" still works.
    func testTextReaderStaysPutWhileAutoScrollIsOff() async throws {
        let rig = try makeTextRig()
        let player = rig.harness.player, id = rig.harness.id, settings = rig.harness.settings
        let saved = settings.readerAutoScroll
        addTeardownBlock { @MainActor in settings.readerAutoScroll = saved }
        settings.readerAutoScroll = false
        try narrate(player, bookID: id, textOffset: 6_000)
        player.seek(to: 1)
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertEqual(rig.offset, 0, accuracy: 0.5, "Auto-scroll is off: the reader must not move by itself")

        rig.following.goToNarration()
        let asked = await eventually { rig.offset > 0 }
        XCTAssertTrue(asked, "An explicit Go to reading still shows the spoken passage")

        settings.readerAutoScroll = true
        try narrate(player, bookID: id, textOffset: 0)
        let followed = await eventually { rig.offset < 1 }
        XCTAssertTrue(followed, "Turning auto-scroll back on resumes following")
    }

    func testTextReaderStopsFollowingAfterAManualScrollAndResumesOnNarrationActions() async throws {
        let rig = try makeTextRig()
        let player = rig.harness.player, id = rig.harness.id
        try narrate(player, bookID: id, textOffset: 0)
        _ = await eventually { player.readerPairing.isPaired }

        rig.manualScroll(to: 1_000)
        let manual = rig.offset
        XCTAssertGreaterThan(manual, 0)
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertEqual(rig.offset, manual, accuracy: 0.5, "A manual scroll must not be undone by following")
        XCTAssertTrue(rig.following.isSuspended)
        XCTAssertFalse(player.readerPairing.isPaired)

        player.seek(to: 1)
        let resumed = await eventually { rig.offset < 1 && player.readerPairing.isPaired }
        XCTAssertTrue(resumed, "A seek must make the reader follow again")

        rig.manualScroll(to: 1_000)
        rig.manualScroll(to: 0)
        XCTAssertTrue(player.readerPairing.isPaired)
        try narrate(player, bookID: id, textOffset: 6_000)
        try await Task.sleep(nanoseconds: 800_000_000)
        XCTAssertEqual(rig.offset, 0, accuracy: 0.5, "Seeing the narrated passage again does not resume following")
        XCTAssertTrue(rig.following.isSuspended)

        rig.following.goToNarration()
        let asked = await eventually { rig.offset > 0 && player.readerPairing.isPaired }
        XCTAssertTrue(asked, "Go to reading resumes following")
        XCTAssertFalse(rig.following.isSuspended)
    }

    /// FOLLOW-NO-FORCED-RETURN-RESUME-BUTTON: an icon-only button offers to resume, only while paused and with the chrome.
    func testResumeFollowingButtonShowsOnlyWhilePausedAndFollowsTheChrome() async throws {
        let rig = try makeTextRig()
        let player = rig.harness.player
        try narrate(player, bookID: rig.harness.id, textOffset: 0)
        _ = await eventually { player.readerPairing.isPaired }
        func find(in view: NSView) -> NSButton? {
            if let button = view as? NSButton, button.accessibilityIdentifier() == "reader.resumeFollowing" { return button }
            return view.subviews.lazy.compactMap { find(in: $0) }.first
        }
        let button = try XCTUnwrap(find(in: rig.harness.controller.view), "The reader needs a resume button")
        XCTAssertTrue(button.isHidden, "Nothing to resume while following")

        rig.manualScroll(to: 1_000)
        let shown = await eventually { !button.isHidden }
        XCTAssertTrue(shown, "A manual scroll pauses following and offers to resume")
        XCTAssertEqual(button.accessibilityLabel(), L10n.string("reader.resumeFollowing"))
        XCTAssertEqual(button.imagePosition, .imageOnly)

        rig.harness.composition.setChromeHidden(true)
        XCTAssertTrue(button.isHidden, "The button hides with the chrome")
        rig.harness.composition.setChromeHidden(false)
        XCTAssertFalse(button.isHidden)

        button.performClick(nil)
        let resumed = await eventually { rig.offset < 1 && button.isHidden }
        XCTAssertTrue(resumed, "The button resumes following and goes away")
        XCTAssertFalse(rig.following.isSuspended)
    }

    /// A finished manual conversion of the rig's book, narrating the converter's chapter 0.
    private func narrateConversion(_ rig: TextRig, map: ReaderConversionChapterMap?) async throws {
        let player = rig.harness.player, id = rig.harness.id
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent("axis-\(UUID().uuidString)", isDirectory: true).resolvingSymlinksInPath()
        addTeardownBlock { try? FileManager.default.removeItem(at: root) }
        let outputs = RustConversionOutputStore(root: root)
        let job = "manual-\(UUID().uuidString)"
        let lease = try await outputs.begin(bookID: id, jobID: job, cancel: {})
        let records = root.appendingPathComponent(".jobs", isDirectory: true)
        try FileManager.default.createDirectory(at: records, withIntermediateDirectories: true)
        try JSONSerialization.data(withJSONObject: ["job_id": job, "metadata": ["input": "/books/a.epub"]])
            .write(to: records.appendingPathComponent("\(job).json"))
        await outputs.finish(lease)
        player.playbackClock.audioOutput.rustOutputs = outputs
        player.playbackClock.audioOutput.converterChapterMap = { _ in map }

        UserDefaults.standard.set(id, forKey: ReaderSessionState.currentlyReadingBookIDKey)
        UserDefaults.standard.set(id, forKey: AudioPlayer.currentBookIDDefaultsKey)
        UserDefaults.standard.set(0, forKey: AudioPlayer.readerCurrentChapterIndexDefaultsKey)
        player.services.navigation.rememberReaderPlaybackAnchor()
        player.setSnapshot(try JSONDecoder().decode(JobSnapshot.self, from: Data("""
            {"jobId":"\(job)","state":"finished","chapterIndexBase":0,"chapterProgress":[
                {"index":0,"status":"completed","downloadUrl":"file:///tmp/follow.mp3","textOffset":0}]}
            """.utf8)))
        player.services.observation.publishCurrentChapter()
        player.playbackPlayingChanged(true)
    }

    private func resumeButton(in view: NSView) -> NSButton? {
        if let button = view as? NSButton, button.accessibilityIdentifier() == "reader.resumeFollowing" { return button }
        return view.subviews.lazy.compactMap { self.resumeButton(in: $0) }.first
    }

    /// CONVERTER-AXIS-NARRATED-CHAPTER: resuming goes to the reader's chapter, not the converter's number.
    func testResumeFollowingGoesToTheTranslatedChapterOfAManualConversion() async throws {
        let rig = try makeTextRig()
        let map = try JSONDecoder().decode(ReaderConversionChapterMap.self,
            from: Data(#"{"coreToReader":{"0":2},"coreTextChars":{}}"#.utf8))
        try await narrateConversion(rig, map: map)
        let button = try XCTUnwrap(resumeButton(in: rig.harness.controller.view))

        rig.manualScroll(to: 1_000)
        let offered = await eventually { !button.isHidden }
        XCTAssertTrue(offered)

        button.performClick(nil)
        let resumed = await eventually { rig.harness.document.selectedChapter == 2 && button.isHidden }
        XCTAssertTrue(resumed, "The button must reach the narrated chapter and resume following")
        XCTAssertFalse(rig.following.isSuspended)
    }

    func testResumeFollowingAppearsWhenTheMapArrivesWhilePaused() async throws {
        let rig = try makeTextRig()
        let map = try JSONDecoder().decode(ReaderConversionChapterMap.self,
            from: Data(#"{"coreToReader":{"0":2},"coreTextChars":{}}"#.utf8))
        try await narrateConversion(rig, map: nil)
        let (maps, deliver) = AsyncStream<ReaderConversionChapterMap>.makeStream()
        rig.harness.player.playbackClock.audioOutput.converterChapterMap = { _ in
            var iterator = maps.makeAsyncIterator()
            return await iterator.next()
        }
        // The next queue asks for the map again.
        rig.harness.player.playbackClock.audioOutput.didMountQueue(for: rig.harness.player.snapshot?.jobId)
        let button = try XCTUnwrap(resumeButton(in: rig.harness.controller.view))
        rig.manualScroll(to: 1_000)
        let suspended = await eventually { rig.following.isSuspended }
        XCTAssertTrue(suspended)
        rig.harness.player.playbackPlayingChanged(false)
        XCTAssertTrue(button.isHidden)

        deliver.yield(map)

        let offered = await eventually { !button.isHidden }
        XCTAssertTrue(offered)
    }

    func testResumeFollowingIsNotOfferedWithoutAChapterMap() async throws {
        let rig = try makeTextRig()
        try await narrateConversion(rig, map: nil)
        let button = try XCTUnwrap(resumeButton(in: rig.harness.controller.view))

        rig.manualScroll(to: 1_000)
        let suspended = await eventually { rig.following.isSuspended }
        XCTAssertTrue(suspended)
        XCTAssertTrue(button.isHidden, "A button that cannot move the reader must not be offered")
        XCTAssertEqual(rig.harness.document.selectedChapter, 0)
    }

    /// REMOTE-JUMP-LOSES-FOLLOW: a chapter change from the media keys, headset or Now Playing after the user
    /// scrolled away must move the narration and make the reader follow it again.
    func testMediaControlJumpsAfterAManualScrollResumeFollowing() async throws {
        let rig = try makeTextRig()
        let player = rig.harness.player, id = rig.harness.id
        UserDefaults.standard.set(id, forKey: ReaderSessionState.currentlyReadingBookIDKey)
        UserDefaults.standard.set(0, forKey: AudioPlayer.readerCurrentChapterIndexDefaultsKey)
        player.services.navigation.rememberReaderPlaybackAnchor()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("follow-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let entries = try (1...3).map { index -> String in
            let url = folder.appendingPathComponent("\(index).wav")
            try Self.silentWAV(seconds: 30).write(to: url)
            return "{\"index\":\(index),\"status\":\"completed\",\"downloadUrl\":\"\(url.absoluteString)\",\"textOffset\":0}"
        }.joined(separator: ",")
        player.setSnapshot(try JSONDecoder().decode(JobSnapshot.self, from: Data(
            "{\"jobId\":\"\(id)\",\"state\":\"finished\",\"chapterIndexBase\":1,\"chapterProgress\":[\(entries)]}".utf8)))
        player.services.observation.publishCurrentChapter()
        player.playbackPlayingChanged(true)
        _ = await eventually { player.readerPairing.isPaired }

        rig.manualScroll(to: 1_000)
        try await Task.sleep(nanoseconds: 600_000_000)
        XCTAssertTrue(rig.following.isSuspended)

        player.services.system.handleTrackCommand(forward: true)
        player.playbackPlayingChanged(true)
        let followed = await eventually {
            rig.harness.document.selectedChapter == 1 && player.readerPairing.isPaired
        }
        XCTAssertTrue(followed, "chapter \(rig.harness.document.selectedChapter), player \(player.currentChapterIndex), "
            + "offset \(rig.offset), suspended \(rig.following.isSuspended)")
        // The ±N s remote buttons: scroll away again, then jump inside the chapter.
        rig.manualScroll(to: 0)
        rig.manualScroll(to: rig.harness.composition.contentScrollView.documentView!.frame.height - rig.clip.bounds.height)
        try await Task.sleep(nanoseconds: 600_000_000)
        let away = rig.offset
        XCTAssertTrue(rig.following.isSuspended, "The second manual scroll suspends following")
        player.skip(by: 15)
        let refollowed = await eventually { player.readerPairing.isPaired && rig.offset != away }
        XCTAssertTrue(refollowed, "offset \(rig.offset), position \(player.positionSeconds), "
            + "suspended \(rig.following.isSuspended)")
    }

    func testPDFViewFollowsTheNarrationAndStopsAfterAManualPageChange() async throws {
        let harness = try NativeReaderTestHarness(chapters: [])
        harness.installTeardown(in: self)
        harness.document.hasRestoredInitialPosition = true
        let source = try PdfFixture.createMultiPage(pages: [
            (heading: "First page", body: "First readable passage for narration."),
            (heading: "Second page", body: "Second readable passage for narration."),
            (heading: "Third page", body: "Third readable passage for narration.")])
        defer { try? FileManager.default.removeItem(at: source) }
        harness.controller.view.layoutSubtreeIfNeeded()
        _ = await harness.text.showPDF(source)
        let pdf = try XCTUnwrap(harness.composition.contentScrollView.documentView as? MacReaderPDFView)
        // One page at a time, so "visible" means the narrated page and nothing else (continuous mode shows two).
        pdf.displayMode = .singlePage
        pdf.layoutDocumentView()
        XCTAssertEqual(pdf.audioMap?.chapters.count, 3, "The Rust narration axis must map the PDF pages")
        let input = UserInput()
        let following = MacReaderNarrationFollowing(
            document: harness.document, composition: harness.composition, player: harness.player,
            settings: harness.settings, showChapterIndex: { _ in }, isUserInput: { input.active })
        following.observe()
        addTeardownBlock { @MainActor in following.stop() }
        let document = try XCTUnwrap(pdf.document)
        func page() -> Int? { pdf.currentPage.map { document.index(for: $0) } }
        let player = harness.player

        try narrate(player, bookID: harness.id, chapter: 3, textOffset: 0)
        let forward = await eventually { page() == 2 }
        try narrate(player, bookID: harness.id, chapter: 1, textOffset: 0)
        let backward = await eventually { page() == 0 }
        XCTAssertTrue(backward, "Seeking back must move the PDF back")

        input.active = true
        pdf.go(to: try XCTUnwrap(document.page(at: 1)))
        try await Task.sleep(nanoseconds: 300_000_000)
        input.active = false
        try narrate(player, bookID: harness.id, chapter: 3, textOffset: 0)
        try await Task.sleep(nanoseconds: 900_000_000)
        XCTAssertEqual(page(), 1, "A manual page change must not be undone by following")

        player.seek(to: 1)
        let resumed = await eventually { page() == 2 }
        XCTAssertTrue(resumed)
    }

    /// REMOTE-JUMP-LOSES-FOLLOW on a PDF: after the user turned to another page, a media-key chapter change and a
    /// remote skip must turn the PDF back to the narrated page.
    func testMediaControlJumpsAfterAManualPDFPageChangeResumeFollowing() async throws {
        let harness = try NativeReaderTestHarness(chapters: [])
        harness.installTeardown(in: self)
        harness.document.hasRestoredInitialPosition = true
        let source = try PdfFixture.createMultiPage(pages: [
            (heading: "First page", body: "First readable passage for narration."),
            (heading: "Second page", body: "Second readable passage for narration."),
            (heading: "Third page", body: "Third readable passage for narration.")])
        defer { try? FileManager.default.removeItem(at: source) }
        harness.controller.view.layoutSubtreeIfNeeded()
        _ = await harness.text.showPDF(source)
        let pdf = try XCTUnwrap(harness.composition.contentScrollView.documentView as? MacReaderPDFView)
        pdf.displayMode = .singlePage
        pdf.layoutDocumentView()
        let input = UserInput()
        let following = MacReaderNarrationFollowing(
            document: harness.document, composition: harness.composition, player: harness.player,
            settings: harness.settings, showChapterIndex: { _ in }, isUserInput: { input.active })
        following.observe()
        addTeardownBlock { @MainActor in following.stop() }
        let document = try XCTUnwrap(pdf.document)
        func page() -> Int? { pdf.currentPage.map { document.index(for: $0) } }
        let player = harness.player, id = harness.id
        func turnByHand(to index: Int) async throws {
            input.active = true
            pdf.go(to: try XCTUnwrap(document.page(at: index)))
            try await Task.sleep(nanoseconds: 600_000_000)
            input.active = false
        }
        UserDefaults.standard.set(id, forKey: ReaderSessionState.currentlyReadingBookIDKey)
        UserDefaults.standard.set(0, forKey: AudioPlayer.readerCurrentChapterIndexDefaultsKey)
        player.services.navigation.rememberReaderPlaybackAnchor()
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent("follow-pdf-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        addTeardownBlock { try? FileManager.default.removeItem(at: folder) }
        let entries = try (1...3).map { index -> String in
            let url = folder.appendingPathComponent("\(index).wav")
            try Self.silentWAV(seconds: 30).write(to: url)
            return "{\"index\":\(index),\"status\":\"completed\",\"downloadUrl\":\"\(url.absoluteString)\",\"textOffset\":0}"
        }.joined(separator: ",")
        player.setSnapshot(try JSONDecoder().decode(JobSnapshot.self, from: Data(
            "{\"jobId\":\"\(id)\",\"state\":\"finished\",\"chapterIndexBase\":1,\"chapterProgress\":[\(entries)]}".utf8)))
        player.services.observation.publishCurrentChapter()
        player.playbackPlayingChanged(true)
        let paired = await eventually { page() == 0 && player.readerPairing.isPaired }
        XCTAssertTrue(paired, "page \(String(describing: page())), player \(player.currentChapterIndex)")

        try await turnByHand(to: 2)
        XCTAssertTrue(following.isSuspended)
        XCTAssertEqual(page(), 2)

        player.services.system.handleTrackCommand(forward: true)
        player.playbackPlayingChanged(true)
        let followed = await eventually { page() == 1 && player.readerPairing.isPaired }
        XCTAssertTrue(followed, "page \(String(describing: page())), player \(player.currentChapterIndex), "
            + "suspended \(following.isSuspended)")

        try await turnByHand(to: 0)
        XCTAssertTrue(following.isSuspended, "The second manual page change suspends following")
        player.skip(by: 15)
        let refollowed = await eventually { page() == 1 && player.readerPairing.isPaired }
        XCTAssertTrue(refollowed, "page \(String(describing: page())), position \(player.positionSeconds), "
            + "suspended \(following.isSuspended)")
    }

    /// PDF-SCROLL-MODE-FOLLOW-HIGHLIGHT: in continuous scrolling a page taller than the window is "visible" while the
    /// narrated line is below the window, so the reader never scrolled to it and the highlight was never seen.
    func testScrollingPDFViewKeepsTheNarratedLineOnScreen() async throws {
        let harness = try NativeReaderTestHarness(chapters: [])
        harness.installTeardown(in: self)
        harness.document.hasRestoredInitialPosition = true
        let source = try PdfFixture.createMultiPage(pages: [(heading: "Long page",
            body: (["amber", "birch", "cedar", "delta", "ember", "fjord", "grove", "heron", "inlet", "jetty", "knoll", "larch",
                    "marsh", "nettle", "orchid", "pebble", "quartz", "reed", "sorrel", "thistle", "umber", "vale", "willow", "yarrow"]
                .map { "The \($0) river keeps flowing past the quiet bank." } + ["Lighthouse signals the harbor."])
                .joined(separator: "\n"))])
        defer { try? FileManager.default.removeItem(at: source) }
        harness.controller.view.layoutSubtreeIfNeeded()
        _ = await harness.text.showPDF(source)
        let pdf = try XCTUnwrap(harness.composition.contentScrollView.documentView as? MacReaderPDFView)
        pdf.displayMode = .singlePageContinuous
        pdf.autoScales = false
        pdf.scaleFactor = 3
        pdf.layoutDocumentView()
        let page = try XCTUnwrap(pdf.document?.page(at: 0))
        let text = try XCTUnwrap(pdf.audioMap?.chapters.first?.text)
        let spoken = try XCTUnwrap(text.range(of: "Lighthouse"), "Narration text: \(text)")
        let offset = text.utf16.distance(from: text.utf16.startIndex, to: spoken.lowerBound)
        let onPage = (try XCTUnwrap(page.string) as NSString).range(of: "Lighthouse")
        let line = try XCTUnwrap(page.selection(for: onPage)).bounds(for: page)
        func shown() -> Bool {
            let rect = pdf.convert(line, from: page)
            return pdf.bounds.contains(CGPoint(x: pdf.bounds.midX, y: rect.midY))
        }
        pdf.go(to: PDFDestination(page: page, at: CGPoint(x: 0, y: page.bounds(for: .cropBox).maxY)))
        XCTAssertFalse(shown(), "The fixture must start with the narrated line below the window")
        let following = MacReaderNarrationFollowing(
            document: harness.document, composition: harness.composition, player: harness.player,
            settings: harness.settings, showChapterIndex: { _ in }, isUserInput: { false })
        following.observe()
        addTeardownBlock { @MainActor in following.stop() }

        try narrate(harness.player, bookID: harness.id, textOffset: offset)
        let followed = await eventually { shown() }
        XCTAssertTrue(followed, "The narrated line must be scrolled into the window")
    }

    /// MAC-PDF-NARRATION-HIGHLIGHT: iOS paints the narrated passage on the PDF page; the Mac reader painted nothing.
    func testPDFReaderHighlightsTheNarratedPassageOnlyWhileFollowAudioIsEnabled() async throws {
        let harness = try NativeReaderTestHarness(chapters: [])
        harness.installTeardown(in: self)
        harness.document.hasRestoredInitialPosition = true
        let source = try PdfFixture.createMultiPage(pages: [
            (heading: "First page", body: "First readable passage for narration.")])
        defer { try? FileManager.default.removeItem(at: source) }
        harness.controller.view.layoutSubtreeIfNeeded()
        _ = await harness.text.showPDF(source)
        let pdf = try XCTUnwrap(harness.composition.contentScrollView.documentView as? MacReaderPDFView)
        harness.settings.readerAudioTrackingEnabled = true
        let following = MacReaderNarrationFollowing(
            document: harness.document, composition: harness.composition, player: harness.player,
            settings: harness.settings, showChapterIndex: { _ in }, isUserInput: { false })
        following.observe()
        addTeardownBlock { @MainActor in following.stop() }
        let player = harness.player
        func painted() -> String { (pdf.highlightedSelections ?? []).compactMap(\.string).joined() }

        try narrate(player, bookID: harness.id, textOffset: 0)
        let item = OutputItem()
        output(player, item: item, at: 1)
        let highlighted = await eventually { painted().contains("First") }
        XCTAssertTrue(highlighted, "The narrated PDF passage must be painted, got '\(painted())'")

        player.playbackPlayingChanged(false)
        try await Task.sleep(nanoseconds: 1_100_000_000)
        XCTAssertTrue(painted().contains("First"), "A pause keeps the passage where narration resumes")

        harness.settings.readerAudioTrackingEnabled = false
        let cleared = await eventually { painted().isEmpty }
        XCTAssertTrue(cleared, "Turning follow audio off must remove the highlight")
    }

    /// A move the user starts while the narrated page is still on screen can end after the input event
    /// (scroll animation). The narration did not move, so the reader must not pull back (as on iOS).
    func testPDFViewDoesNotPullBackWhenAUsersMoveEndsOutsideTheInputEvent() async throws {
        let harness = try NativeReaderTestHarness(chapters: [])
        harness.installTeardown(in: self)
        harness.document.hasRestoredInitialPosition = true
        let source = try PdfFixture.createMultiPage(pages: [
            (heading: "First page", body: "First readable passage for narration."),
            (heading: "Second page", body: "Second readable passage for narration."),
            (heading: "Third page", body: "Third readable passage for narration.")])
        defer { try? FileManager.default.removeItem(at: source) }
        harness.controller.view.layoutSubtreeIfNeeded()
        _ = await harness.text.showPDF(source)
        let pdf = try XCTUnwrap(harness.composition.contentScrollView.documentView as? MacReaderPDFView)
        pdf.displayMode = .singlePage
        pdf.layoutDocumentView()
        let input = UserInput()
        let following = MacReaderNarrationFollowing(
            document: harness.document, composition: harness.composition, player: harness.player,
            settings: harness.settings, showChapterIndex: { _ in }, isUserInput: { input.active })
        following.observe()
        addTeardownBlock { @MainActor in following.stop() }
        let document = try XCTUnwrap(pdf.document)
        func page() -> Int? { pdf.currentPage.map { document.index(for: $0) } }

        try narrate(harness.player, bookID: harness.id, chapter: 1, textOffset: 0)
        let paired = await eventually { page() == 0 && harness.player.readerPairing.isPaired }
        XCTAssertTrue(paired, "The reader starts on the narrated page")

        // No input event is current when the move lands.
        pdf.go(to: try XCTUnwrap(document.page(at: 1)))
        try narrate(harness.player, bookID: harness.id, chapter: 1, textOffset: 0)
        try await Task.sleep(nanoseconds: 900_000_000)
        XCTAssertEqual(page(), 1, "The reader must not pull back while the narration stays on the page it left")

        try narrate(harness.player, bookID: harness.id, chapter: 3, textOffset: 0)
        harness.player.seek(to: 1)
        let resumed = await eventually { page() == 2 }
        XCTAssertTrue(resumed, "An explicit narration jump follows again")
    }

    /// MAC-PDF-HIGHLIGHT-NEW-JOB: on an installation that never opened an EPUB there is no saved reader chapter.
    /// Play on a new job from the PDF reader must still bind the audio to that reader: it highlights, follows, and
    /// the reader's Play continues the audio.
    func testNewListeningFromAPDFWithNoSavedReaderChapterIsHighlightedAndFollowed() async throws {
        let harness = try NativeReaderTestHarness(chapters: [])
        harness.installTeardown(in: self)
        harness.document.hasRestoredInitialPosition = true
        let source = try PdfFixture.createMultiPage(pages: [
            (heading: "First page", body: "First readable passage for narration."),
            (heading: "Second page", body: "Second readable passage for narration."),
            (heading: "Third page", body: "Third readable passage for narration.")])
        defer { try? FileManager.default.removeItem(at: source) }
        UserDefaults.standard.removeObject(forKey: AudioPlayer.readerCurrentChapterIndexDefaultsKey)
        UserDefaults.standard.removeObject(forKey: AudioPlayer.readerCurrentPageRatioDefaultsKey)
        UserDefaults.standard.set(harness.id, forKey: ReaderSessionState.currentlyReadingBookIDKey)
        harness.controller.view.layoutSubtreeIfNeeded()
        _ = await harness.text.showPDF(source)
        let pdf = try XCTUnwrap(harness.composition.contentScrollView.documentView as? MacReaderPDFView)
        pdf.displayMode = .singlePage
        pdf.layoutDocumentView()
        harness.settings.readerAudioTrackingEnabled = true
        let following = MacReaderNarrationFollowing(
            document: harness.document, composition: harness.composition, player: harness.player,
            settings: harness.settings, showChapterIndex: { _ in }, isUserInput: { false })
        following.observe()
        addTeardownBlock { @MainActor in following.stop() }
        let document = try XCTUnwrap(pdf.document)
        func page() -> Int? { pdf.currentPage.map { document.index(for: $0) } }
        func painted() -> String { (pdf.highlightedSelections ?? []).compactMap(\.string).joined() }
        let player = harness.player, id = harness.id

        // As ReaderListeningSession starts a new job: the pending snapshot, then Play.
        player.play(snapshot: .listeningPending(jobID: id, bookTitle: "Reader seam", bookAuthor: nil, chapters: []),
                    startingAt: 0, restoreAutoplay: false)
        player.resume()
        XCTAssertTrue(player.isPlaybackForReaderBook(id), "The new job belongs to the open PDF reader")

        func narrateJob(chapter: Int) throws {
            player.setSnapshot(try JSONDecoder().decode(JobSnapshot.self, from: Data("""
                {"jobId":"\(id)","state":"finished","chapterIndexBase":1,"chapterProgress":[
                    {"index":\(chapter),"status":"completed","downloadUrl":"file:///tmp/follow.mp3","textOffset":0}]}
                """.utf8)))
            player.services.observation.publishCurrentChapter()
            player.playbackPlayingChanged(true)
        }
        try narrateJob(chapter: 1)
        let item = OutputItem()
        output(player, item: item, at: 1)
        let highlighted = await eventually { painted().contains("First") }
        XCTAssertTrue(highlighted, "The narrated passage must be painted, got '\(painted())'")

        try narrateJob(chapter: 3)
        let followed = await eventually { page() == 2 }
        XCTAssertTrue(followed, "The PDF must follow the narration, page \(String(describing: page()))")

        // The reader now publishes the page it shows, so Play there continues this audio.
        player.playbackPlayingChanged(false)
        player.playbackPauseOwnershipChanged(true)
        let published = await eventually { player.location.readerChapter == 2 }
        XCTAssertTrue(published, "reader chapter \(String(describing: player.location.readerChapter))")
        XCTAssertEqual(player.playTapDecision(readerChapterIndex: 2, readerPageRatio: player.location.pageRatio),
                       .resume, "Play on the narrated page continues instead of starting again")
    }

    /// SHARED-A7: in whole-book scrolling the narrated chapter may be the neighbour already on screen. iOS holds
    /// there; the Mac reader only looked at the active chapter and pulled the neighbour to its top.
    func testNarrationInAVisibleNeighbourChapterIsPairedAndDoesNotMoveTheReader() async throws {
        let chapters: [EbookFulltext.Chapter] = (1...3).map { index in
            NativeReaderTestHarness.chapter("Chapter \(index).\n\n" + String(repeating:
                "Travellers crossed the quiet valley and followed the winding river through the forest.\n\n", count: 30),
                index: index, name: "Chapter \(index)")
        }
        let harness = try NativeReaderTestHarness(chapters: chapters)
        harness.installTeardown(in: self)
        harness.document.hasRestoredInitialPosition = true
        let savedLayout = harness.settings.readerLayout, savedColumns = harness.settings.readerColumns
        addTeardownBlock { @MainActor in
            harness.settings.readerLayout = savedLayout
            harness.settings.readerColumns = savedColumns
        }
        harness.settings.readerLayout = .scrolling
        harness.settings.readerColumns = 1
        harness.controller.view.layoutSubtreeIfNeeded()
        harness.showChapter(0)
        harness.controller.view.layoutSubtreeIfNeeded()
        let mounted = await eventually { harness.text.continuous.isMounted(1) }
        XCTAssertTrue(mounted, "The next chapter must be mounted below the first")
        let clip = harness.composition.contentScrollView.contentView
        let offset = harness.composition.textView.frame.height - clip.bounds.height / 2
        clip.scroll(to: NSPoint(x: 0, y: offset))
        harness.composition.contentScrollView.reflectScrolledClipView(clip)
        let following = MacReaderNarrationFollowing(
            document: harness.document, composition: harness.composition, player: harness.player,
            settings: harness.settings, showChapterIndex: { [harness] in harness.showChapter($0) },
            isUserInput: { false },
            neighbourVisibility: { [harness] in
                harness.text.neighbourSpokenLineIsVisible(chapter: $0, characterOffset: $1)
            })
        following.observe()
        addTeardownBlock { @MainActor in following.stop() }

        try narrate(harness.player, bookID: harness.id, chapter: 2, textOffset: 0)
        let paired = await eventually { harness.player.readerPairing.isPaired }
        XCTAssertTrue(paired, "The narrated line of the next chapter is on screen")
        XCTAssertEqual(harness.document.selectedChapter, 0, "A visible narration must not move the reader")
        XCTAssertEqual(clip.bounds.origin.y, offset, accuracy: 1)
    }

    func testOnlyUserInputEventsCountAsManualMoves() throws {
        func event(_ type: NSEvent.EventType) -> NSEvent? {
            switch type {
            case .keyDown:
                return NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                        context: nil, characters: " ", charactersIgnoringModifiers: " ", isARepeat: false, keyCode: 49)
            case .leftMouseUp:
                return NSEvent.mouseEvent(with: .leftMouseUp, location: .zero, modifierFlags: [], timestamp: 0, windowNumber: 0,
                                          context: nil, eventNumber: 0, clickCount: 1, pressure: 0)
            default:
                return NSEvent.otherEvent(with: .applicationDefined, location: .zero, modifierFlags: [], timestamp: 0,
                                          windowNumber: 0, context: nil, subtype: 0, data1: 0, data2: 0)
            }
        }
        XCTAssertTrue(MacReaderNarrationFollowing.isUserInput(event(.keyDown)))
        XCTAssertTrue(MacReaderNarrationFollowing.isUserInput(event(.leftMouseUp)))
        XCTAssertFalse(MacReaderNarrationFollowing.isUserInput(event(.applicationDefined)),
                       "Application-defined events (layout, timers) are not the user")
        XCTAssertFalse(MacReaderNarrationFollowing.isUserInput(nil), "No current event: PDFKit or layout moved the viewport")
    }
}
#endif