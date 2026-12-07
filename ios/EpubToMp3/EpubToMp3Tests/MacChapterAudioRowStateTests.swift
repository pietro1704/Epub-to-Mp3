#if os(macOS)
import XCTest
@testable import EpubToMp3

/// MAC-16E-PARITY-AUDIT: the macOS Contents rows show the same audio states as the iPhone 16e:
/// preparing, waiting for Wi-Fi (button disabled), failed (retry), downloaded and text only.
@MainActor
final class MacChapterAudioRowStateTests: XCTestCase {
    func testRowStatesMatchTheIPhoneContents() {
        func make(_ state: LocalAudioArtifactStore.ArtifactState?, downloaded: Bool = false,
                  hasDownloads: Bool = true, isChapter: Bool = true) -> MacChapterAudioRowState {
            MacChapterAudioRowState(isDownloaded: downloaded, artifact: state, hasDownloads: hasDownloads,
                                    isChapterRow: isChapter)
        }
        let preparing = make(.generating)
        XCTAssertEqual(preparing.statusText, L10n.string("toc.audioPreparing"))
        XCTAssertFalse(preparing.isButtonEnabled)
        XCTAssertEqual(preparing.symbol, "arrow.triangle.2.circlepath.circle")

        let wifi = make(.waitingForWiFi)
        XCTAssertEqual(wifi.statusText, L10n.string("toc.waitingForWiFi"))
        XCTAssertFalse(wifi.isButtonEnabled)
        XCTAssertEqual(wifi.symbol, "wifi")

        let failed = make(.failed)
        XCTAssertEqual(failed.statusText, L10n.string("player.downloadFailed"))
        XCTAssertTrue(failed.isButtonEnabled)
        XCTAssertEqual(failed.symbol, "arrow.clockwise.circle")

        let done = make(nil, downloaded: true)
        XCTAssertEqual(done.statusText, L10n.string("toc.downloaded"))
        XCTAssertEqual(done.symbol, "checkmark.circle.fill")
        XCTAssertTrue(done.isButtonEnabled)

        let textOnly = make(nil, hasDownloads: false)
        XCTAssertEqual(textOnly.statusText, L10n.string("toc.textOnly"))
        XCTAssertTrue(textOnly.isButtonHidden)

        let header = make(nil, hasDownloads: false, isChapter: false)
        XCTAssertEqual(header.statusText, "")
        XCTAssertTrue(header.isButtonHidden)

        let idle = make(nil)
        XCTAssertEqual(idle.statusText, "")
        XCTAssertEqual(idle.symbol, "arrow.down.circle")
        XCTAssertTrue(idle.isButtonEnabled)
    }

    /// MAC-TOC-CHARS-COUNT-20261207: the row shows the chapter size like the iPhone 16e, ahead of the audio state.
    func testRowShowsTheCharacterCountLikeTheIPhoneContents() {
        let chars = L10n.string("toc.charsCount", 1234)
        let idle = MacChapterAudioRowState(isDownloaded: false, artifact: nil, hasDownloads: true,
                                           isChapterRow: true, charCount: 1234)
        XCTAssertEqual(idle.statusText, chars)
        let done = MacChapterAudioRowState(isDownloaded: true, artifact: nil, hasDownloads: true,
                                           isChapterRow: true, charCount: 1234)
        XCTAssertEqual(done.statusText, chars + " · " + L10n.string("toc.downloaded"))
        let textOnly = MacChapterAudioRowState(isDownloaded: false, artifact: nil, hasDownloads: false,
                                               isChapterRow: true, charCount: 1234)
        XCTAssertEqual(textOnly.statusText, chars + " · " + L10n.string("toc.textOnly"))
        let header = MacChapterAudioRowState(isDownloaded: false, artifact: nil, hasDownloads: false,
                                             isChapterRow: false, charCount: nil)
        XCTAssertEqual(header.statusText, "")
    }
}
#endif
