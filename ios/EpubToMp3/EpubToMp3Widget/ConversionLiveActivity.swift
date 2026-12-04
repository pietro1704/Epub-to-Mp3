#if canImport(ActivityKit) && os(iOS)
import ActivityKit
import SwiftUI
import WidgetKit

// Conversion Live Activity (iOS 16.2+).
// `ConversionActivityAttributes` lives in Shared/Integrations and is a source of
// both the main app and the widget extension targets.

// MARK: - Widget

@available(iOS 16.2, *)
struct ConversionLiveActivityWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ConversionActivityAttributes.self) { context in
            LockScreenLiveActivityView(context: context)
                .activityBackgroundTint(Color(.systemBackground))
                .widgetURL(WidgetDeepLinks.open(bookId: context.attributes.bookId))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Image(systemName: "waveform.path")
                        .foregroundStyle(.tint)
                        .font(.title2)
                        .accessibilityHidden(true)
                }
                DynamicIslandExpandedRegion(.trailing) {
                    ConversionPercentText(state: context.state)
                        .font(.title3.weight(.semibold))
                }
                DynamicIslandExpandedRegion(.center) {
                    Text(context.state.bookTitle ?? context.attributes.bookTitle)
                        .font(.subheadline.weight(.semibold))
                        .lineLimit(1)
                }
                DynamicIslandExpandedRegion(.bottom) {
                    VStack(spacing: 6) {
                        ProgressView(value: context.state.progressFraction)
                            .tint(Color.accentColor)
                            .accessibilityHidden(true)
                        HStack {
                            Text(LocalizedStringKey(context.state.statusLocalizationKey))
                                .lineLimit(1)
                            Spacer(minLength: 8)
                            ConversionRemainingText(state: context.state)
                        }
                        .font(.caption)
                        .foregroundStyle(.secondary)
                    }
                }
            } compactLeading: {
                Image(systemName: "waveform.path")
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
            } compactTrailing: {
                // Compact has room for a few characters only: the percent, never the countdown.
                ConversionPercentText(state: context.state)
                    .font(.caption2.weight(.semibold))
                    .frame(maxWidth: 40)
            } minimal: {
                ZStack {
                    Circle().stroke(Color.secondary.opacity(0.3), lineWidth: 2)
                    Circle()
                        .trim(from: 0, to: CGFloat(context.state.progressFraction))
                        .stroke(Color.accentColor, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .accessibilityElement(children: .ignore)
                .accessibilityLabel(Text(String(format: NSLocalizedString("liveActivity.percentComplete", comment: ""),
                                                context.state.percentValue)))
            }
            .widgetURL(WidgetDeepLinks.open(bookId: context.attributes.bookId))
        }
    }
}

// MARK: - Shared pieces

/// "42%" with a spoken "42 percent complete".
@available(iOS 16.2, *)
private struct ConversionPercentText: View {
    let state: ConversionActivityProgress

    var body: some View {
        Text("\(state.percentValue)%")
            .monospacedDigit()
            .lineLimit(1)
            .minimumScaleFactor(0.8)
            .accessibilityLabel(Text(String(format: NSLocalizedString("liveActivity.percentComplete", comment: ""),
                                            state.percentValue)))
    }
}

/// System-driven countdown to Rust's estimated end. It ticks without any update from the app, which may be
/// suspended, and shows nothing when Rust has no estimate yet.
@available(iOS 16.2, *)
private struct ConversionRemainingText: View {
    let state: ConversionActivityProgress

    var body: some View {
        if let end = state.estimatedEnd, state.remaining(at: Date()) != nil {
            Text(timerInterval: Date()...end, pauseTime: nil, countsDown: true, showsHours: true)
                .monospacedDigit()
                .multilineTextAlignment(.trailing)
                .accessibilityLabel(Text("liveActivity.timeRemaining"))
        }
    }
}

// MARK: - Lock Screen / Banner Layout

@available(iOS 16.2, *)
private struct LockScreenLiveActivityView: View {
    let context: ActivityViewContext<ConversionActivityAttributes>
    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Image(systemName: "waveform.path")
                    .foregroundStyle(.tint)
                    .accessibilityHidden(true)
                Text(context.state.bookTitle ?? context.attributes.bookTitle)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Spacer(minLength: 8)
                ConversionPercentText(state: context.state)
                    .font(.title3.weight(.semibold))
            }
            ProgressView(value: context.state.progressFraction)
                .tint(Color.accentColor)
                .accessibilityHidden(true)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text(detailLine)
                    .lineLimit(1)
                Spacer(minLength: 8)
                ConversionRemainingText(state: context.state)
            }
            .font(.caption)
            .foregroundStyle(.secondary)
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
    }

    /// Current chapter while converting, otherwise the phase ("Paused, resumes automatically").
    private var detailLine: LocalizedStringKey {
        if (context.state.phase ?? .converting) == .converting,
           let chapter = context.state.currentChapterName, !chapter.isEmpty {
            return LocalizedStringKey(chapter)
        }
        return LocalizedStringKey(context.state.statusLocalizationKey)
    }
}
#endif
