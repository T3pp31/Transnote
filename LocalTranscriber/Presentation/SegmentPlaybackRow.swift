import SwiftUI

struct SegmentPlaybackRow: View {
    let segment: TranscriptSegment
    let text: String
    let isPlaying: Bool
    let playbackPositionText: String
    let isPaused: Bool
    let onTap: () -> Void
    let onPause: () -> Void
    let onResume: () -> Void
    let onStop: () -> Void
    let onTextChange: (String) -> Void
    var forceReduceMotion: Bool = false

    @State private var isHovered = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(alignment: .firstTextBaseline, spacing: 10) {
            Button(action: onTap) {
                HStack(alignment: .firstTextBaseline, spacing: 6) {
                    Image(systemName: isPlaying ? "speaker.wave.2.fill" : "play.fill")
                        .font(.caption)
                        .foregroundStyle(isPlaying ? Color.accentColor : .secondary)
                        .frame(width: DesignTokens.Icon.compact)
                        .symbolEffect(.variableColor, isActive: isPlaying && !shouldReduceMotion)

                    Text(segment.formattedStartTime)
                        .font(.caption.monospacedDigit())
                        .foregroundStyle(.secondary)
                        .frame(width: 72, alignment: .leading)
                }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(
                String(
                    format: NSLocalizedString("%@を再生", comment: "Play segment accessibility label"),
                    segment.accessibilityStartTimestamp
                )
            )
            .accessibilityAction(named: "停止") {
                onStop()
            }

            if isPlaying {
                Button(
                    isPaused
                        ? NSLocalizedString("再開", comment: "Resume segment playback")
                        : NSLocalizedString("一時停止", comment: "Pause segment playback")
                ) {
                    if isPaused {
                        onResume()
                    } else {
                        onPause()
                    }
                }
                .buttonStyle(.borderless)
                .controlSize(.mini)
                .accessibilityLabel(
                    isPaused
                        ? NSLocalizedString("再生を再開", comment: "Resume playback accessibility label")
                        : NSLocalizedString("再生を一時停止", comment: "Pause playback accessibility label")
                )
                .accessibilityIdentifier(AccessibilityID.segmentPauseResumeButton)
            }

            if isPlaying, !playbackPositionText.isEmpty {
                SegmentRemainingTimeLabel(text: playbackPositionText)
            }

            TextField(
                "",
                text: Binding(
                    get: { text },
                    set: { onTextChange($0) }
                )
            )
            .textFieldStyle(.plain)
            .frame(maxWidth: .infinity, alignment: .leading)
            .multilineTextAlignment(.leading)
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background {
            RoundedRectangle(cornerRadius: DesignTokens.Corner.segment)
                .fill(backgroundColor)
        }
        .overlay(alignment: .leading) {
            if isPlaying {
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(Color.accentColor)
                    .frame(width: 3)
                    .padding(.vertical, 4)
            }
        }
        .onHover { hovering in
            if shouldReduceMotion {
                isHovered = hovering
            } else {
                withAnimation(.easeInOut(duration: 0.15)) {
                    isHovered = hovering
                }
            }
        }
        .accessibilityElement(children: .contain)
    }

    private var shouldReduceMotion: Bool {
        forceReduceMotion || reduceMotion
    }

    private var backgroundColor: Color {
        if isPlaying {
            return Color.accentColor.opacity(0.18)
        }
        if isHovered {
            return Color.secondary.opacity(0.08)
        }
        return Color.clear
    }
}

struct SegmentRemainingTimeLabel: View {
    let text: String

    var body: some View {
        Text(String(format: NSLocalizedString("残り %@", comment: "Remaining playback time"), text))
            .font(.caption2.monospacedDigit())
            .foregroundStyle(Color.accentColor)
            .accessibilityLabel(
                String(
                    format: NSLocalizedString("残り時間 %@", comment: "Remaining playback time accessibility label"),
                    text
                )
            )
    }
}
