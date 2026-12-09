import SwiftUI

struct EmptyStateView: View {
    let message: String
    let isBusy: Bool

    var body: some View {
        VStack(spacing: DesignTokens.Spacing.compactSpacing) {
            Image(systemName: isBusy ? "waveform" : "doc.text.magnifyingglass")
                .font(.system(size: DesignTokens.Icon.hero))
                .foregroundStyle(.secondary)
            Text(message)
                .foregroundStyle(.secondary)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(DesignTokens.Spacing.sectionSpacing)
        .accessibilityElement(children: .combine)
        .accessibilityIdentifier(AccessibilityID.emptyState)
    }
}
