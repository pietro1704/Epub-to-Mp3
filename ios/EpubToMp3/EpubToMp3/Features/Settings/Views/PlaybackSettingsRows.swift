#if os(iOS)
import UIKit

@MainActor
struct PlaybackSettingsRows {
    let tableView: UITableView
    let settings: AppSettings
    /// The last row of Playback: the "Resume playback when the app opens" switch.
    nonisolated static let resumeOnOpenRow = 6

    func cell(for indexPath: IndexPath) -> UITableViewCell {
        let cell = tableView.dequeueReusableCell(withIdentifier: "Cell", for: indexPath)
        var content = cell.defaultContentConfiguration()
        if indexPath.row == Self.resumeOnOpenRow {
            content.text = L10n.string("settings.resumePlaybackOnOpen")
            content.secondaryText = L10n.string("settings.resumePlaybackOnOpenDescription")
            content.textProperties.numberOfLines = 0
            content.secondaryTextProperties.numberOfLines = 0
            content.image = UIImage(systemName: "play.circle")
            cell.contentConfiguration = content
            cell.accessoryType = .none
            cell.accessibilityIdentifier = "settings.resumePlaybackOnOpen.row"
            cell.accessibilityLabel = content.text
            let toggle = UISwitch()
            toggle.isOn = settings.resumePlaybackOnOpen
            toggle.accessibilityIdentifier = "settings.resumePlaybackOnOpen"
            toggle.accessibilityLabel = content.text
            toggle.addAction(UIAction { [weak settings = self.settings, weak toggle] _ in
                guard let toggle else { return }
                settings?.resumePlaybackOnOpen = toggle.isOn
            }, for: .valueChanged)
            cell.accessoryView = toggle
            return cell
        }
        cell.accessoryView = nil
        if indexPath.row >= 3 {
            let lengths = PlaybackResumeRewind.Length.allCases
            let length = lengths[min(indexPath.row - 3, lengths.count - 1)]
            content.text = L10n.string(length.titleKey)
            content.secondaryText = PlaybackResumeRewind.label(seconds: settings.resumeRewindSeconds(length))
            content.image = UIImage(systemName: length.symbol)
            cell.contentConfiguration = content
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityIdentifier = length.titleKey
            return cell
        }
        if indexPath.row == 2 {
            content.text = L10n.string("settings.remoteButtons")
            content.secondaryText = settings.remoteButtonMode.title
            content.image = UIImage(systemName: "car")
            cell.contentConfiguration = content
            cell.accessoryType = .disclosureIndicator
            cell.accessibilityIdentifier = "settings.remoteButtons"
            return cell
        }
        content.text = indexPath.row == 0
            ? L10n.string("settings.skipForward")
            : L10n.string("settings.skipBackward")
        let seconds = indexPath.row == 0 ? settings.playbackForwardSeconds : settings.playbackBackwardSeconds
        content.secondaryText = L10n.string("settings.seconds", Int(seconds))
        content.image = UIImage(systemName: indexPath.row == 0 ? "goforward" : "gobackward")
        cell.contentConfiguration = content
        cell.accessoryType = .disclosureIndicator
        cell.accessibilityIdentifier = indexPath.row == 0 ? "settings.skipForward" : "settings.skipBackward"
        return cell
    }

}
#endif
