#if os(iOS)
import Combine
import UIKit

/// Icon-only "back to following" control, on screen only while a manual move keeps following paused.
final class ReaderResumeFollowingButton: UIButton {
    static func make(action: @escaping () -> Void) -> ReaderResumeFollowingButton {
        let button = ReaderResumeFollowingButton(type: .system)
        var configuration = UIButton.Configuration.filled()
        configuration.image = UIImage(systemName: "arrow.clockwise")
        configuration.cornerStyle = .capsule
        button.configuration = configuration
        button.accessibilityIdentifier = "reader.resumeFollowing"
        button.accessibilityLabel = L10n.string("reader.resumeFollowing")
        button.addAction(UIAction { _ in action() }, for: .touchUpInside)
        button.isHidden = true
        button.translatesAutoresizingMaskIntoConstraints = false
        return button
    }
}

/// Publishes whether the visible page holds the narrated passage, so the expanded player can offer
/// "Go to reading" only when the reader and the narration have diverged. Read-only: it never moves the reader.
@MainActor
final class ReaderNarrationPairingPresentation {
    private let document: ReaderBookDocument
    private let player: AudioPlayer
    private let composition: ReaderViewComposition
    private var observations: Set<AnyCancellable> = []
    private var isObserving = false
    private let follower: ReaderNarrationFollower
    /// Whole-book scroll: whether the spoken character of a mounted neighbour chapter (reader position, rendered
    /// character offset) is already on screen. nil when the neighbour is not mounted or scroll is per chapter.
    var neighbourVisibility: ((_ readerChapter: Int, _ characterOffset: (String) -> Int) -> Bool?)?

    /// `reveal` moves the reader to the spoken passage (READER-FOLLOW-NARRATION).
    init(document: ReaderBookDocument, player: AudioPlayer, composition: ReaderViewComposition,
         reveal: @escaping (ReaderPlaybackLocation) -> Void) {
        self.document = document
        self.player = player
        self.composition = composition
        follower = ReaderNarrationFollower(player: player, bookID: document.book.id, reveal: reveal)
    }

    /// A page turn, scroll drag or chapter change made by the user: the reader stops following until the
    /// narration is on screen again or the user moves the narration.
    func userNavigated() { follower.userTurnedThePage() }

    func userAskedToGoToReading() { follower.userAskedToGoToReading() }

    var isFollowPaused: Bool { follower.isSuspended }
    /// Also called on every refresh, because closing the audio changes what can be resumed.
    var onFollowStateChange: (() -> Void)?

    func observe() {
        guard !isObserving else { return }
        isObserving = true
        follower.onSuspensionChange = { [weak self] in self?.onFollowStateChange?() }
        player.readerPages = ReaderPageSource(current: { [weak self] in self?.currentPageNumber() },
                                              narrated: { [weak self] in self?.pageNumber(of: $0) })
        follower.start { [weak self] in self?.refresh() }
        player.playbackClock.audioOutput.$position
            .throttle(for: .milliseconds(400), scheduler: DispatchQueue.main, latest: true)
            .sink { [weak self] _ in self?.refresh() }
            .store(in: &observations)
        player.objectWillChange
            .receive(on: DispatchQueue.main)
            .sink { [weak self] in self?.refresh() }
            .store(in: &observations)
        refresh()
    }

    func stop() {
        observations.removeAll()
        follower.stop()
        isObserving = false
        player.readerPairing.release(owner: ObjectIdentifier(self))
    }

    /// Call after anything that moves the viewport or changes the chapter.
    func refresh() {
        guard isObserving else { return }
        onFollowStateChange?()
        // A PDF has its own follower and pairing (ReaderPDFPresentation). The text follower sees an empty text view:
        // publishing here would report "not paired" and its reveal would undo a manual page turn.
        guard composition.contentSurface.kind != .pdf else { return }
        let location = ReaderPlaybackLocation(player: player)
        let paired = computePaired(location: location)
        player.readerPairing.publish(paired: paired, owner: ObjectIdentifier(self))
        let pages: (Int, Int)?
        if !paired, let shown = currentPageNumber(), let location, let narrated = pageNumber(of: location) {
            pages = (shown, narrated)
        } else {
            pages = nil
        }
        follower.evaluate(paired: paired, pages: pages)
    }

    private func computePaired(location: ReaderPlaybackLocation?) -> Bool {
        guard player.isPlaybackForReaderBook(document.book.id),
              let chapter = currentChapter,
              let location else { return false }
        if location.chapterIndex != chapter.zeroBasedEpubIndex, let neighbour = neighbourPairing(for: location) {
            return neighbour
        }
        let textView = composition.textView
        let offset = location.chapterIndex == chapter.zeroBasedEpubIndex
            ? location.characterOffset(chapter: chapter, renderedText: textView.text) : nil
        return ReaderNarrationPairing.isPaired(
            spokenChapter: location.chapterIndex, spokenOffset: offset,
            readerChapter: chapter.zeroBasedEpubIndex, visible: Self.visibleCharacterRange(in: textView, scrollView: composition.scrollView))
    }

    /// The spoken chapter may be a visible neighbour of the active one in whole-book scrolling.
    private func neighbourPairing(for location: ReaderPlaybackLocation) -> Bool? {
        guard let chapters = document.fulltext?.chapters,
              let index = chapters.firstIndex(where: { $0.zeroBasedEpubIndex == location.chapterIndex }),
              let visibility = neighbourVisibility else { return nil }
        let chapter = chapters[index]
        return visibility(index) { location.characterOffset(chapter: chapter, renderedText: $0) }
    }

    private func currentPageNumber() -> Int? {
        if composition.contentSurface.kind == .pdf { return composition.contentSurface.pdfPresentation?.currentPageNumber }
        guard composition.textViewport.numbersPages else { return nil }
        return composition.textViewport.pageNumber(at: composition.scrollView.contentOffset.y)
    }

    private func pageNumber(of location: ReaderPlaybackLocation) -> Int? {
        if composition.contentSurface.kind == .pdf { return composition.contentSurface.pdfPresentation?.pageNumber(of: location) }
        guard composition.textViewport.numbersPages, let chapter = currentChapter,
              location.chapterIndex == chapter.zeroBasedEpubIndex else { return nil }
        let textView = composition.textView
        let offset = location.characterOffset(chapter: chapter, renderedText: textView.text)
        return composition.textViewport.pageNumber(containingCharacterAt: offset)
    }

    private var currentChapter: EbookFulltext.Chapter? {
        if let chapters = document.fulltext?.chapters, chapters.indices.contains(document.selectedChapter) {
            return chapters[document.selectedChapter]
        }
        return document.activePreparedChapter?.chapter
    }

    static func visibleCharacterRange(in textView: UITextView, scrollView: UIScrollView) -> NSRange? {
        guard textView.textStorage.length > 0, scrollView.bounds.height > 0 else { return nil }
        let manager = textView.layoutManager
        var rect = scrollView.convert(scrollView.bounds, to: textView)
        rect.origin.y -= textView.textContainerInset.top
        let glyphs = manager.glyphRange(forBoundingRect: rect, in: textView.textContainer)
        guard glyphs.length > 0 else { return nil }
        return manager.characterRange(forGlyphRange: glyphs, actualGlyphRange: nil)
    }
}
#endif
