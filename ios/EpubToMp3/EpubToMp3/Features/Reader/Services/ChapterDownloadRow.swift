import Foundation

/// The state and look of a Contents row's audio button, shared by Mac and iOS. Rust decides the state.
struct ChapterDownloadRow: Equatable {
    enum State: String, Decodable {
        case notDownloaded, preparing, waitingForWifi, failed, downloaded
    }

    let state: State

    init(downloaded: Bool, artifact: LocalAudioArtifactStore.ArtifactState?) {
        struct Response: Decodable { let state: State }
        var request: [String: Any] = ["downloaded": downloaded]
        request["artifact"] = artifact?.rawValue
        let response = (try? JSONSerialization.data(withJSONObject: request))
            .flatMap { try? ConverterFFIAdapter.shared.chapterDownloadStateJSON(request: $0) }
            .flatMap { try? JSONDecoder().decode(Response.self, from: $0) }
        state = response?.state ?? (downloaded ? .downloaded : .notDownloaded)
    }

    var isWorking: Bool { state == .preparing || state == .waitingForWifi }

    var statusText: String? {
        switch state {
        case .downloaded: return L10n.string("toc.downloaded")
        case .preparing: return L10n.string("toc.audioPreparing")
        case .waitingForWifi: return L10n.string("toc.waitingForWiFi")
        case .failed: return L10n.string("player.downloadFailed")
        case .notDownloaded: return nil
        }
    }

    var symbol: String {
        switch state {
        case .downloaded: return "checkmark.circle.fill"
        case .preparing: return "arrow.triangle.2.circlepath.circle"
        case .waitingForWifi: return "wifi"
        case .failed: return "arrow.clockwise.circle"
        case .notDownloaded: return "arrow.down.circle"
        }
    }
}
