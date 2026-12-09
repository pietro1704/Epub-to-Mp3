#if os(iOS)
import Foundation

enum SettingsSection: Int, CaseIterable {
    case runtime
    case playback
    case reader
    case storage
    case advanced
    case about
    var rowCount: Int {
        switch self {
        case .runtime:
            return 1
        case .playback:
            return PlaybackSettingsRows.resumeOnOpenRow + 1
        case .reader:
            return 8
        case .storage:
            return 8
        case .advanced:
            return SettingsCellPresentation.AdvancedRow.allCases.count
        case .about:
            return 3
        }
    }

    var title: String {
        switch self {
        case .runtime:
            return L10n.string("settings.audioEngine")
        case .playback:
            return L10n.string("settings.playback")
        case .reader:
            return L10n.string("settings.reader")
        case .storage:
            return L10n.string("settings.storage")
        case .advanced:
            return L10n.string("settings.advanced")
        case .about:
            return L10n.string("settings.about")
        }
    }

    func footer(settings: AppSettings) -> String? {
        switch self {
        case .runtime:
            return L10n.string("settings.audioEngineFooter")
        case .playback:
            return L10n.string("settings.playbackFooter") + "\n\n" + L10n.string("settings.resumeRewindFooter")
        case .reader:
            return L10n.string("settings.readerFooter")
        case .storage:
            return L10n.string("settings.storageFooter")
        case .advanced:
            return nil
        case .about:
            return nil
        }
    }
}
#endif
