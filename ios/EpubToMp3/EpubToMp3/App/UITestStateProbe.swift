#if os(iOS) && DEBUG
import MediaPlayer
import UIKit

/// With `-uiTestStateProbe`, a 1 pt element on the key window exposes state that XCUITest cannot
/// read from outside the process: the idle timer, the system Now Playing dictionary and the page curl.
/// Debug builds only; the value is one JSON object, refreshed several times a second.
@MainActor
enum UITestStateProbe {
    static let identifier = "uiTest.stateProbe"
    private static var timer: Timer?
    private static let label = UILabel()

    /// `-uiTestKeepScreenOn on|off` also sets the reader setting, so the test starts from a known state.
    static func installIfRequested(settings: AppSettings) {
        let arguments = ProcessInfo.processInfo.arguments
        guard arguments.contains("-uiTestStateProbe") else { return }
        if let flag = arguments.firstIndex(of: "-uiTestKeepScreenOn"), arguments.indices.contains(flag + 1) {
            settings.keepScreenOn = arguments[flag + 1] == "on"
        }
        timer = Timer.scheduledTimer(withTimeInterval: 0.25, repeats: true) { _ in
            MainActor.assumeIsolated { refresh() }
        }
    }

    private static func refresh() {
        guard let window = UIApplication.shared.connectedScenes.compactMap({ $0 as? UIWindowScene })
            .flatMap(\.windows).first(where: \.isKeyWindow) else { return }
        if label.superview !== window {
            label.frame = CGRect(x: 0, y: 0, width: 1, height: 1)
            label.alpha = 0.01
            label.isAccessibilityElement = true
            label.accessibilityIdentifier = identifier
            window.addSubview(label)
        }
        window.bringSubviewToFront(label)
        let info = MPNowPlayingInfoCenter.default().nowPlayingInfo
        let state: [String: Any] = [
            "idleTimerDisabled": UIApplication.shared.isIdleTimerDisabled,
            "nowPlayingTitle": info?[MPMediaItemPropertyTitle] as? String ?? "",
            "nowPlayingDuration": info?[MPMediaItemPropertyPlaybackDuration] as? Double ?? -1,
            "nowPlayingElapsed": info?[MPNowPlayingInfoPropertyElapsedPlaybackTime] as? Double ?? -1,
            "nowPlayingRate": info?[MPNowPlayingInfoPropertyPlaybackRate] as? Double ?? -1,
            "curlTurns": ReaderPageCurl.debugTurns,
            "curlStyle": ReaderPageCurl.debugStyle,
            "curlDrags": ReaderPageNavigation.debugCurlDrags,
            "curlRelease": ReaderPageNavigation.debugLastRelease,
        ]
        if let data = try? JSONSerialization.data(withJSONObject: state, options: [.sortedKeys]),
           let text = String(data: data, encoding: .utf8) {
            label.accessibilityValue = text
        }
    }
}
#endif
