#if os(iOS)
import UIKit

@MainActor
final class ReaderPlaybackSettingsChoices {
    private weak var controller: UITableViewController?
    private let settings: AppSettings
    private let player: AudioPlayer
    private let playbackSection: Int
    private let resumeSection: Int
    private let readerSection: Int

    init(controller: UITableViewController, settings: AppSettings, player: AudioPlayer,
         playbackSection: Int, resumeSection: Int, readerSection: Int) {
        self.controller = controller
        self.settings = settings
        self.player = player
        self.playbackSection = playbackSection
        self.resumeSection = resumeSection
        self.readerSection = readerSection
    }

    func handlePlaybackSelection(row: Int) {
        if row >= PlaybackSettingsRows.resumeOnOpenRow {
            if row == PlaybackSettingsRows.resumeOnOpenRow {
                settings.resumePlaybackOnOpen.toggle()
            } else {
                settings.resumePlaybackAfterInterruption.toggle()
            }
            controller?.tableView.reloadSections(IndexSet(integer: resumeSection), with: .none)
            return
        }
        if row >= PlaybackSettingsRows.resumeFirstRow {
            let lengths = PlaybackResumeRewind.Length.allCases
            let length = lengths[row - PlaybackSettingsRows.resumeFirstRow]
            let choices = PlaybackResumeRewind.embedded.choices(length)
            guard !choices.isEmpty else { return }
            SettingsChoicePresentation.present(
                controller: controller,
                title: L10n.string(length.titleKey),
                options: choices.map { (PlaybackResumeRewind.label(seconds: $0), $0) },
                currentValue: settings.resumeRewindSeconds(length)
            ) { [weak self] value in
                guard let self else { return }
                self.settings.setResumeRewindSeconds(value, for: length)
                self.controller?.tableView.reloadSections(IndexSet(integer: self.resumeSection), with: .none)
            }
            return
        }
        if row == 2 {
            SettingsChoicePresentation.present(
                controller: controller,
                title: L10n.string("settings.remoteButtons"),
                options: RemoteButtonMode.allCases.map { ($0.title, $0) },
                currentValue: settings.remoteButtonMode
            ) { [weak self] value in
                guard let self else { return }
                self.settings.remoteButtonMode = value
                self.controller?.tableView.reloadSections(IndexSet(integer: self.playbackSection), with: .none)
            }
            return
        }
        let forward = row == 0
        SettingsChoicePresentation.present(
            controller: controller,
            title: forward ? L10n.string("settings.skipForward") : L10n.string("settings.skipBackward"),
            options: [15, 30, 45, 60].map { (L10n.string("settings.seconds", $0), Double($0)) },
            currentValue: forward ? settings.playbackForwardSeconds : settings.playbackBackwardSeconds
        ) { [weak self] value in
            guard let self else { return }
            if forward {
                self.settings.playbackForwardSeconds = value
            } else {
                self.settings.playbackBackwardSeconds = value
            }
            self.player.refreshRemoteSkipIntervals()
            self.controller?.tableView.reloadSections(IndexSet(integer: self.playbackSection), with: .none)
        }
    }

    func handleReaderSelection(row: Int) {
        switch row {
        case 0: break // Point-valued rows are adjusted by their native preset slider.
        case 1:
            controller?.navigationController?.pushViewController(
                ReaderFontChoiceController(settings: settings) { [weak self] in
                    self?.controller?.tableView.reloadData()
                }, animated: true)
        case 2:
            SettingsChoicePresentation.present(
            controller: controller,
                title: L10n.string("settings.theme"),
                options: ReaderTheme.allCases.map { ($0.displayName, $0) },
                currentValue: settings.readerTheme
            ) { [weak self] value in
                self?.settings.readerTheme = value
            }
        case 3:
            SettingsChoicePresentation.present(
            controller: controller,
                title: L10n.string("settings.layout"),
                options: ReaderLayout.allCases.map { ($0.displayName, $0) },
                currentValue: settings.readerLayout
            ) { [weak self] value in
                self?.settings.readerLayout = value
            }
        case 4, 5: break
        case 6:
            settings.readerAutoScroll.toggle()
        case 8:
            settings.keepScreenOn.toggle()
        default:
            settings.readerAudioTrackingEnabled.toggle()
        }
        controller?.tableView.reloadSections(IndexSet(integer: readerSection), with: .none)
    }


}
#endif
