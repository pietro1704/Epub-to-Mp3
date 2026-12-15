import Foundation
#if os(iOS)
import UIKit
#endif

/// What an in-app Play tap does, shared by the Mac and iOS readers; each shows the choice with its own alert.
@MainActor
enum ReaderPlaybackTap {
    struct StartChoice {
        let message: String
        let returnTitle: String
        let listenTitle: String
        /// Continue the narration where it stopped.
        let resume: () -> Void
        /// Narrate from the page on screen.
        let listen: () -> Void
    }

    static func perform(player: AudioPlayer, chapterIndex: Int, pageRatio: Double?,
                        listenHere: @escaping () -> Void, offer: (StartChoice) -> Void) {
        switch player.playTapDecision(readerChapterIndex: chapterIndex, readerPageRatio: pageRatio) {
        case .pause: player.pause()
        case .resume: player.resume()
        case .startFromReaderPage: listenHere()
        case .offerStartChoice:
            let copy = player.resumeChoiceCopy(readerChapterIndex: chapterIndex)
            offer(StartChoice(message: copy.message, returnTitle: copy.returnTitle, listenTitle: copy.listenTitle,
                resume: {
                    player.rememberReaderPlaybackAnchor()
                    player.resume()
                }, listen: listenHere))
        }
    }
}

#if os(iOS)
/// Routes an in-app Play tap through the reader's live page anchor.
/// System media commands deliberately bypass this handler because they have
/// no presentation surface for a start-position choice.
@MainActor
enum ReaderPlaybackTapHandler {
    static func handle(player: AudioPlayer, presenting viewController: UIViewController) {
        guard let chapterIndex = player.location.readerChapter else {
            player.togglePlayPause()
            return
        }
        let pageRatio = player.location.pageRatio
        ReaderPlaybackTap.perform(player: player, chapterIndex: chapterIndex, pageRatio: pageRatio,
            listenHere: {
                player.startFromReaderPage(
                    chapterIndex,
                    sentenceId: player.location.sentenceID,
                    sentenceOffsetRatio: pageRatio
                )
            }, offer: { present($0, from: viewController) })
    }

    private static func present(_ choice: ReaderPlaybackTap.StartChoice,
                                from viewController: UIViewController) {
        guard viewController.presentedViewController == nil else { return }
        let alert = UIAlertController(
            title: L10n.string("player.divergence.title"),
            message: choice.message,
            preferredStyle: .actionSheet
        )
        alert.addAction(UIAlertAction(title: choice.returnTitle, style: .default) { _ in choice.resume() })
        alert.addAction(UIAlertAction(title: choice.listenTitle, style: .default) { _ in choice.listen() })
        alert.addAction(UIAlertAction(title: L10n.string("common.cancel"), style: .cancel))
        if let popover = alert.popoverPresentationController {
            popover.sourceView = viewController.view
            popover.sourceRect = viewController.view.bounds
        }
        viewController.present(alert, animated: true)
    }
}
#endif
