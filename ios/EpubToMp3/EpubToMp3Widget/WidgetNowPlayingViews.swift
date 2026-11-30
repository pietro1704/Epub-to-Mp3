import WidgetKit
import SwiftUI
import AppIntents

// MARK: Now Playing — Medium controls

@available(iOS 17.0, *)
private struct NowPlayingControls: View {
    let isPlaying: Bool

    var body: some View {
        HStack(spacing: 16) {
            Button(intent: TogglePlayPauseIntent()) {
                Image(systemName: isPlaying ? "pause.fill" : "play.fill")
                    .font(.title3)
            }
            .buttonStyle(.plain)

            Button(intent: SkipForward30Intent()) {
                Image(systemName: "goforward.30")
                    .font(.title3)
            }
            .buttonStyle(.plain)
        }
        .foregroundStyle(.primary)
    }
}

// MARK: Now Playing — Widget

@available(iOS 17.0, *)
struct NowPlayingWidget: Widget {
    let kind = "NowPlayingWidget"

    var body: some WidgetConfiguration {
        StaticConfiguration(kind: kind, provider: NowPlayingProvider()) { entry in
            NowPlayingEntryView(entry: entry)
                .containerBackground(.fill.tertiary, for: .widget)
                .widgetURL(WidgetDeepLinks.player(bookId: entry.bookId))
        }
        .configurationDisplayName("widget.nowPlaying")
        .description("widget.playbackDescription")
        .supportedFamilies([.systemSmall, .systemMedium])
        .contentMarginsDisabled()
    }
}

@available(iOS 17.0, *)
struct NowPlayingEntryView: View {
    @Environment(\.widgetFamily) private var family
    let entry: NowPlayingEntry

    var body: some View {
        switch family {
        case .systemSmall:
            NowPlayingSmallView(entry: entry)
        default:
            NowPlayingMediumView(entry: entry) { NowPlayingControls(isPlaying: entry.isPlaying) }
        }
    }
}
