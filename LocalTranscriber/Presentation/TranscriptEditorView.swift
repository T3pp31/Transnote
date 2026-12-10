import SwiftUI

struct TranscriptEditorView: View {
    @Binding var text: String
    let isEditable: Bool
    let isBusy: Bool
    let segments: [TranscriptSegment]?
    let playingSegmentID: UUID?
    let playbackPositionText: String
    @Binding var isEditing: Bool
    let onSegmentTap: (TranscriptSegment) -> Void
    let onSegmentTextChange: (UUID, String) -> Void
    let onCopy: () -> Void
    let onSegmentPause: () -> Void
    let onSegmentResume: () -> Void
    let isSegmentPaused: Bool
    let onStopPlayback: () -> Void
    var needsModelDownload: Bool = false
    var onTranscriptTextChange: ((String) -> Void)? = nil
    var isTextEmpty: Bool? = nil
    var editingSegmentID: UUID? = nil
    var editingSegmentText: String? = nil
    var forceReduceMotion: Bool = false

    @FocusState private var isEditorFocused: Bool
    @Environment(\.colorScheme) private var colorScheme

    private var resolvedIsTextEmpty: Bool {
        isTextEmpty ?? text.isEmpty
    }

    private var hasPlayableSegments: Bool {
        guard let segments else { return false }
        return !segments.isEmpty
    }

    static func shouldShowDisplayModePicker(isEditable: Bool, hasPlayableSegments: Bool) -> Bool {
        isEditable && hasPlayableSegments
    }

    static func shouldUseTextEditorForSettledTranscript(isEditable: Bool, segments: [TranscriptSegment]?) -> Bool {
        isEditable && segments?.isEmpty == true
    }

    private var isShowingEmptyPlaceholder: Bool {
        resolvedIsTextEmpty && !isBusy && !isEditable
    }

    private let cornerRadius: CGFloat = DesignTokens.Corner.card
    private let cardPadding: CGFloat = DesignTokens.Card.padding

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
                .padding(.bottom, DesignTokens.Spacing.controlSpacing)

            Divider()
                .overlay(DesignTokens.Colors.border(colorScheme))
                .padding(.bottom, DesignTokens.Spacing.controlSpacing)

            editorContent
        }
        .padding(cardPadding)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(cardSurface)
        .opacity(isShowingEmptyPlaceholder ? 0.72 : 1)
        .accessibilityElement(children: .contain)
        .onChange(of: isEditing) { isEditing in
            if isEditing {
                isEditorFocused = true
            }
        }
        .onChange(of: isEditable) { _ in
            enterTextEditingIfSettledWithoutSegments()
        }
        .onChange(of: segments?.count) { _ in
            enterTextEditingIfSettledWithoutSegments()
        }
    }

    private func enterTextEditingIfSettledWithoutSegments() {
        if Self.shouldUseTextEditorForSettledTranscript(isEditable: isEditable, segments: segments) {
            isEditing = true
        }
    }

    @ViewBuilder
    private var editorContent: some View {
        Group {
            if isEditable {
                if isEditing {
                    TextEditor(text: $text)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .padding(DesignTokens.Spacing.compactSpacing)
                        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
                        .background(
                            RoundedRectangle(cornerRadius: DesignTokens.Corner.inner, style: .continuous)
                                .fill(Color(NSColor.textBackgroundColor).opacity(0.6))
                        )
                        .overlay(
                            RoundedRectangle(cornerRadius: DesignTokens.Corner.inner, style: .continuous)
                                .strokeBorder(DesignTokens.Colors.border(colorScheme), lineWidth: 1)
                        )
                        .focused($isEditorFocused)
                        .accessibilityIdentifier(AccessibilityID.transcriptTextEditor)
                        .onChange(of: text) { newValue in
                            onTranscriptTextChange?(newValue)
                        }
                } else if hasPlayableSegments, let segments {
                    segmentPlaybackView(segments: segments)
                } else {
                    VStack(alignment: .leading, spacing: DesignTokens.Spacing.compactSpacing) {
                        readOnlyTextView
                        if !text.isEmpty {
                            Text("タイムスタンプ情報がないため、クリック再生は利用できません。編集モードでテキストを修正できます。")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }
                }
            } else {
                readOnlyTextView
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
    }

    private var cardSurface: some View {
        RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
            .fill(Color(NSColor.controlBackgroundColor))
            .overlay {
                RoundedRectangle(cornerRadius: cornerRadius, style: .continuous)
                    .strokeBorder(DesignTokens.Colors.border(colorScheme), lineWidth: 1)
            }
    }

    private var header: some View {
        HStack {
            Text("文字起こし結果")
                .font(.headline)
                .accessibilityAddTraits(.isHeader)
                .accessibilityLabel("文字起こし")
            if isBusy, !resolvedIsTextEmpty {
                Text(
                    NSLocalizedString("途中結果", comment: "Partial transcription result badge")
                )
                .font(.caption.weight(.semibold))
                .padding(.horizontal, 8)
                .padding(.vertical, 3)
                .background(
                    Capsule(style: .continuous)
                        .fill(Color.orange.opacity(0.16))
                )
                .foregroundStyle(.orange)
                .accessibilityLabel(
                    NSLocalizedString("途中結果", comment: "Partial transcription result badge")
                )
            }
            Spacer()
            if Self.shouldShowDisplayModePicker(isEditable: isEditable, hasPlayableSegments: hasPlayableSegments) {
                Picker("表示", selection: $isEditing) {
                    Text(
                        NSLocalizedString("セグメント", comment: "Segment playback mode picker label")
                    ).tag(false)
                    Text("編集").tag(true)
                }
                .pickerStyle(.segmented)
                .frame(minWidth: 120)
                .accessibilityLabel("表示モード")
                .accessibilityHint(
                    NSLocalizedString(
                        "セグメント再生モードと編集モードを切り替えます",
                        comment: "Segment playback and edit mode picker hint"
                    )
                )
                .accessibilityIdentifier(AccessibilityID.displayModePicker)
            }
            if isEditing {
                copyButton
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .help("文字起こし結果全体をコピー（⌘⇧C）")
            } else {
                copyButton
                    .keyboardShortcut("c", modifiers: [.command, .shift])
                    .help("文字起こし結果全体をコピー（⌘⇧C）")
            }
        }
    }

    private var copyButton: some View {
        Button("コピー") {
            onCopy()
        }
        .disabled(resolvedIsTextEmpty)
        .accessibilityLabel("文字起こしをコピー")
        .accessibilityHint("クリップボードに文字起こし結果全体をコピーします")
        .accessibilityIdentifier(AccessibilityID.copyButton)
    }

    private var readOnlyTextView: some View {
        ScrollView {
            if text.isEmpty {
                EmptyStateView(message: emptyStateMessage, isBusy: isBusy)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(DesignTokens.Spacing.compactSpacing)
            } else {
                Text(text)
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(DesignTokens.Spacing.compactSpacing)
                    .accessibilityIdentifier(AccessibilityID.transcriptResultText)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.Corner.inner, style: .continuous)
                .fill(Color(NSColor.textBackgroundColor).opacity(0.6))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Corner.inner, style: .continuous)
                .strokeBorder(DesignTokens.Colors.border(colorScheme), lineWidth: 1)
        )
    }

    private var emptyStateMessage: String {
        if isBusy {
            return NSLocalizedString("処理が完了するまでお待ちください", comment: "Wait for processing empty state")
        }
        if needsModelDownload {
            return NSLocalizedString(
                "初回はモデルのダウンロードが必要です。音声ファイルを選択・ドロップ後、「文字起こしを開始」してください。",
                comment: "Empty state prompting model download"
            )
        }
        return NSLocalizedString("音声ファイルをドロップまたは選択して、文字起こしを開始してください", comment: "Empty state prompting file selection")
    }

    private func segmentPlaybackView(segments: [TranscriptSegment]) -> some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 4) {
                ForEach(segments.indices, id: \.self) { index in
                    let segment = segments[index]
                    let isPlaying = playingSegmentID == segment.id
                    SegmentPlaybackRow(
                        segment: segment,
                        text: editingSegmentID == segment.id ? (editingSegmentText ?? segment.text) : segment.text,
                        isPlaying: isPlaying,
                        playbackPositionText: isPlaying ? playbackPositionText : "",
                        isPaused: isSegmentPaused,
                        onTap: { onSegmentTap(segment) },
                        onPause: onSegmentPause,
                        onResume: onSegmentResume,
                        onStop: onStopPlayback,
                        onTextChange: { newText in onSegmentTextChange(segment.id, newText) },
                        forceReduceMotion: forceReduceMotion
                    )
                    .accessibilityIdentifier(AccessibilityID.segmentRow(index: index))
                }
            }
            .padding(DesignTokens.Spacing.compactSpacing)
        }
        .accessibilityIdentifier(AccessibilityID.segmentPlaybackContainer)
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .topLeading)
        .background(
            RoundedRectangle(cornerRadius: DesignTokens.Corner.inner, style: .continuous)
                .fill(Color(NSColor.textBackgroundColor).opacity(0.6))
        )
        .overlay(
            RoundedRectangle(cornerRadius: DesignTokens.Corner.inner, style: .continuous)
                .strokeBorder(DesignTokens.Colors.border(colorScheme), lineWidth: 1)
        )
    }
}
