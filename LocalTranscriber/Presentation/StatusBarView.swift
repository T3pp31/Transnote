import SwiftUI

struct StatusBarView: View {
    let uiState: TranscriptionUIState
    let progress: TranscriptionProgressDisplay
    let canCancel: Bool
    let cancelAccessibilityLabel: String
    let cancelHelp: String
    let onCancel: () -> Void
    var forceReduceMotion: Bool = false

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        HStack(spacing: DesignTokens.Spacing.controlSpacing) {
            statusContent
            Spacer(minLength: DesignTokens.Spacing.compactSpacing)
            if canCancel {
                cancelButton
            }
        }
        .frame(minHeight: 28)
    }

    @ViewBuilder
    private var statusContent: some View {
        switch uiState {
        case .idle:
            Label(
                NSLocalizedString("待機中", comment: "Idle state label"),
                systemImage: "circle.dashed"
            )
            .foregroundStyle(.secondary)
        case .preparing, .transcribing:
            activeProgressRow
        case .done:
            Label("完了", systemImage: "checkmark.circle.fill")
                .foregroundStyle(DesignTokens.Colors.success)
        case .error(let message):
            Label(message, systemImage: "exclamationmark.triangle.fill")
                .foregroundStyle(DesignTokens.Colors.error)
                .lineLimit(2)
        }
    }

    private var activeProgressRow: some View {
        HStack(spacing: 10) {
            PhaseIconView(phase: progress.phase, reduceMotion: reduceMotion || forceReduceMotion)

            progressBar

            VStack(alignment: .leading, spacing: 2) {
                Text(progress.primaryLabel)
                    .font(.subheadline)
                if let detail = progress.detailLabel {
                    Text(detail)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .lineLimit(2, reservesSpace: true)
                }
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel(progress.accessibilityLabel)
        .accessibilityValue(progress.accessibilityValue)
        .accessibilityAddTraits(shouldAnnounceProgress ? .updatesFrequently : [])
    }

    @ViewBuilder
    private var progressBar: some View {
        switch progress.style {
        case .hidden:
            EmptyView()
        case .indeterminate:
            if forceReduceMotion {
                ProgressView(value: 0)
                    .progressViewStyle(.linear)
                    .frame(width: 120)
            } else {
                ProgressView()
                    .controlSize(.small)
                    .frame(width: 120)
            }
        case .determinate:
            ProgressView(value: progress.fraction ?? 0)
                .progressViewStyle(.linear)
                .frame(maxWidth: 280)
        }
    }

    private var cancelButton: some View {
        Button("キャンセル") {
            onCancel()
        }
        .keyboardShortcut(".", modifiers: [.command])
        .help(cancelHelp)
        .accessibilityLabel(cancelAccessibilityLabel)
        .accessibilityIdentifier(AccessibilityID.statusBarCancelButton)
    }

    private var shouldAnnounceProgress: Bool {
        progress.phase == .downloadingModel || progress.phase == .transcribing
    }
}

struct PhaseIconView: View {
    let phase: TranscriptionProgressPhase
    let reduceMotion: Bool

    var body: some View {
        Image(systemName: symbolName)
            .font(.body)
            .foregroundStyle(foregroundColor)
            .symbolEffect(.variableColor.iterative, isActive: isAnimating && !reduceMotion)
            .frame(width: DesignTokens.Icon.status)
    }

    private var symbolName: String {
        switch phase {
        case .downloadingModel:
            return "arrow.down.circle"
        case .loadingModel:
            return "memorychip"
        case .convertingAudio:
            return "waveform.badge.mic"
        case .transcribing:
            return "waveform"
        case .initializing:
            return "gearshape"
        case .finished:
            return "checkmark.circle.fill"
        }
    }

    private var foregroundColor: Color {
        switch phase {
        case .downloadingModel, .transcribing:
            return .accentColor
        case .finished:
            return DesignTokens.Colors.success
        default:
            return .secondary
        }
    }

    private var isAnimating: Bool {
        switch phase {
        case .downloadingModel, .loadingModel, .convertingAudio, .transcribing, .initializing:
            return true
        case .finished:
            return false
        }
    }
}
