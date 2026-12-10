#if os(iOS)
import UIKit

@MainActor
struct PlaybackSettingsRows {
    let tableView: UITableView
    let settings: AppSettings
    nonisolated static let resumeFirstRow = 3
    nonisolated static let resumeOnOpenRow = 6
    nonisolated static let resumeAfterInterruptionRow = 7
    nonisolated static let resumeRowCount = resumeAfterInterruptionRow - resumeFirstRow + 1

    func cell(for indexPath: IndexPath, row: Int) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "Cell", for: indexPath)
        var content = cell.defaultContentConfiguration()
        if row >= Self.resumeOnOpenRow {
            let isColdOpen = row == Self.resumeOnOpenRow
            let key = isColdOpen ? "settings.resumePlaybackOnOpen" : "settings.resumePlaybackAfterInterruption"
            content.text = L10n.string(key)
            content.secondaryText = L10n.string(key + "Description")
            content.textProperties.numberOfLines = 0
            content.secondaryTextProperties.numberOfLines = 0
            content.image = UIImage(systemName: "play.circle")
            cell.contentConfiguration = content
            cell.accessoryType = .none
            cell.accessibilityIdentifier = key + ".row"
            cell.accessibilityLabel = content.text
            let toggle = UISwitch()
            toggle.isOn = isColdOpen ? settings.resumePlaybackOnOpen : settings.resumePlaybackAfterInterruption
            toggle.accessibilityIdentifier = key
            toggle.accessibilityLabel = content.text
            toggle.addAction(UIAction { [weak settings = self.settings, weak toggle] _ in
                guard let toggle else { return }
                if isColdOpen {
                    settings?.resumePlaybackOnOpen = toggle.isOn
                } else {
                    settings?.resumePlaybackAfterInterruption = toggle.isOn
                }
            }, for: .valueChanged)
            cell.accessoryView = toggle
            return cell
        }
        cell.accessoryView = nil
        if row >= Self.resumeFirstRow {
            let lengths = PlaybackResumeRewind.Length.allCases
            let length = lengths[row - Self.resumeFirstRow]
            content.text = L10n.string(length.titleKey)
            content.secondaryText = PlaybackResumeRewind.label(seconds: settings.resumeRewindSeconds(length))
            content.image = UIImage(systemName: length.symbol)
            cell.contentConfiguration = content
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityIdentifier = length.titleKey
            return cell
        }
        if row == 2 {
            content.text = L10n.string("settings.remoteButtons")
            content.secondaryText = settings.remoteButtonMode.title
            content.image = UIImage(systemName: "car")
            cell.contentConfiguration = content
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityIdentifier = "settings.remoteButtons"
            return cell
        }
        content.text = row == 0
            ? L10n.string("settings.skipForward")
            : L10n.string("settings.skipBackward")
        let seconds = row == 0 ? settings.playbackForwardSeconds : settings.playbackBackwardSeconds
        content.secondaryText = L10n.string("settings.seconds", Int(seconds))
        content.image = UIImage(systemName: row == 0 ? "goforward" : "gobackward")
        cell.contentConfiguration = content
        cell.accessoryType = .disclosureIndicator
        cell.accessibilityIdentifier = row == 0 ? "settings.skipForward" : "settings.skipBackward"
        return cell
    }

}
#endif
