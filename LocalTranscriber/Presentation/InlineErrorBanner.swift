import SwiftUI

struct InlineErrorBanner: View {
    let title: String?
    let message: String
    let canRetry: Bool
    let onRetry: () -> Void
    let onDismiss: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        HStack(alignment: .top, spacing: DesignTokens.Spacing.controlSpacing) {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(DesignTokens.Colors.warning)
                .font(.body)
                .padding(.top, 1)

            VStack(alignment: .leading, spacing: 4) {
                if let title {
                    Text(title)
                        .font(.subheadline.weight(.semibold))
                }
                Text(message)
                    .font(.subheadline)
                    .foregroundStyle(.primary)
                    .fixedSize(horizontal: false, vertical: true)
            }

            Spacer(minLength: DesignTokens.Spacing.compactSpacing)

            if canRetry {
                Button("再試行", action: onRetry)
                    .buttonStyle(.bordered)
                    .controlSize(.small)
            }

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .foregroundStyle(.secondary)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("エラーを閉じる")
        }
        .padding(DesignTokens.Spacing.controlSpacing)
        .background(
            reduceTransparency ? AnyShapeStyle(DesignTokens.Colors.opaqueSurface) : AnyShapeStyle(.regularMaterial),
            in: RoundedRectangle(cornerRadius: DesignTokens.Corner.banner)
        )
        .overlay {
            RoundedRectangle(cornerRadius: DesignTokens.Corner.banner)
                .strokeBorder(DesignTokens.Colors.warning.opacity(0.35), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
    }
}
