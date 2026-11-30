import SwiftUI
#if APP_SHARE_HOST_TESTS
@testable import EpubToMp3
#endif

// MARK: Now Playing — Small

struct NowPlayingSmallView: View {
    let entry: NowPlayingEntry

    var body: some View {
        GeometryReader { geo in
            ZStack(alignment: .bottomLeading) {
                coverImage(from: entry.coverData)
                    // Padding goes inside the frame: padding the full-size frame made the
                    // tile 16 pt larger than the widget and cut the bottom and right edges.
                    .padding(8)
                    .frame(width: geo.size.width, height: geo.size.height)

                LinearGradient(
                    colors: [.clear, .black.opacity(0.8)],
                    startPoint: .center,
                    endPoint: .bottom
                )

                VStack(alignment: .leading, spacing: 2) {
                    if entry.title.isEmpty {
                        Text(L10n.string("widget.noAudiobookPlaying"))
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.6))
                    } else {
                        HStack(spacing: 4) {
                            Image(systemName: entry.isPlaying ? "waveform" : "pause.fill")
                                .font(.system(size: 10))
                                .foregroundStyle(.white.opacity(0.7))
                            Text(L10n.string("widget.nowPlaying"))
                                .font(.system(size: 9, weight: .medium))
                                .textCase(.uppercase)
                                .foregroundStyle(.white.opacity(0.7))
                        }

                        Text(entry.title)
                            .font(.caption)
                            .fontWeight(.semibold)
                            .foregroundStyle(.white)
                            .lineLimit(2)
                            .minimumScaleFactor(0.8)
                        if let chapter = entry.chapterName, !chapter.isEmpty {
                            Text(
                                entry.totalChapters.flatMap { total in
                                    entry.chapterIndex.map { "\(chapter) · \(L10n.string("player.chapterOf", $0 + 1, total))" }
                                } ?? chapter
                            )
                                .font(.caption2)
                                .foregroundStyle(.white.opacity(0.75))
                                .lineLimit(1)
                        }
                        Text(L10n.string("widget.remainingTimes", formatWidgetTime(entry.chapterRemainingSeconds), formatWidgetTime(entry.bookRemainingSeconds)))
                            .font(.system(size: 9, design: .rounded))
                            .foregroundStyle(.white.opacity(0.7))
                            .lineLimit(1)
                            .minimumScaleFactor(0.8)
                    }
                }
                .padding(10)
            }
        }
    }
}
