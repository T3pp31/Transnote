import Combine
import SwiftUI
import UniformTypeIdentifiers

struct MainWindowView: View {
    @StateObject private var viewModel: MainWindowViewModel
    @ObservedObject var updateChecker: UpdateCheckViewModel
    @ObservedObject private var settings: AppSettings
    private let audioImportService: any AudioImporting
    private let copyDiagnostics: () -> Void
    private let makeHistorySearchViewModel: () -> HistorySearchViewModel
    private let appStorage: any AppStorageManaging
    private let becameActivePublisher: AnyPublisher<Void, Never>
    @State private var showingSettings = false
    @State private var showingHistory = false
    @State private var recoveryTranscript: Transcript?
    @State private var externalSelectionGeneration = 0
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.colorSchemeContrast) private var colorSchemeContrast

    init(
        makeViewModel: @escaping () -> MainWindowViewModel,
        settings: AppSettings,
        updateChecker: UpdateCheckViewModel,
        audioImportService: any AudioImporting,
        copyDiagnostics: @escaping () -> Void,
        makeHistorySearchViewModel: @escaping () -> HistorySearchViewModel,
        appStorage: any AppStorageManaging,
        becameActivePublisher: AnyPublisher<Void, Never>
    ) {
        _viewModel = StateObject(wrappedValue: makeViewModel())
        _settings = ObservedObject(wrappedValue: settings)
        _updateChecker = ObservedObject(wrappedValue: updateChecker)
        self.audioImportService = audioImportService
        self.copyDiagnostics = copyDiagnostics
        self.makeHistorySearchViewModel = makeHistorySearchViewModel
        self.appStorage = appStorage
        self.becameActivePublisher = becameActivePublisher
    }

    var body: some View {
        VStack(spacing: 0) {
            inputSection
            resultSection
            footerSection
        }
        .frame(minWidth: 560, minHeight: DesignTokens.Layout.windowMinHeight)
        .onAppear {
            viewModel.refreshModelAvailability()
            viewModel.refreshSelectedFileAvailability()
            updateChecker.checkOnLaunch()
            recoveryTranscript = viewModel.temporaryTranscriptForRecovery()
        }
        .onReceive(becameActivePublisher) { _ in
            viewModel.refreshSelectedFileAvailability()
        }
        .alert(
            "クラッシュ復旧",
            isPresented: Binding(
                get: { recoveryTranscript != nil },
                set: { if !$0 { recoveryTranscript = nil } }
            )
        ) {
            Button("復元") {
                if let transcript = recoveryTranscript {
                    viewModel.restoreTranscript(transcript)
                    viewModel.clearTemporaryTranscript()
                }
                recoveryTranscript = nil
            }
            Button("破棄", role: .destructive) {
                viewModel.clearTemporaryTranscript()
                recoveryTranscript = nil
            }
        } message: {
            Text("前回の文字起こし途中データが見つかりました。復元しますか？")
        }
        .alert(
            "アップデートが利用可能です",
            isPresented: Binding(
                get: { updateChecker.updateOffer != nil },
                set: { if !$0 { updateChecker.dismissUpdateOffer() } }
            )
        ) {
            Button(
                NSLocalizedString("アップデートを入手", comment: "Update alert primary action"),
                action: updateChecker.openDownloadPage
            )
            Button("後で", role: .cancel) {
                updateChecker.dismissUpdateOffer()
            }
        } message: {
            if let offer = updateChecker.updateOffer {
                Text(
                    String(
                        format: NSLocalizedString(
                            "バージョン %@ が利用可能です（現在: %@）。\nアップデートファイル取得後、DMG 内の「インストール.command」を実行してください。\n旧バージョンは自動的に置き換えられます。",
                            comment: "Update available instructions"
                        ),
                        offer.latestVersion,
                        offer.currentVersion
                    )
                )
                if let notes = offer.releaseNotes, !notes.isEmpty {
                    Text(notes)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .padding(.top, 4)
                }
            }
        }
        .alert(
            viewModel.criticalErrorTitle
                ?? NSLocalizedString("エラー", comment: "Generic error title"),
            isPresented: Binding(
                get: { viewModel.criticalErrorMessage != nil },
                set: { if !$0 { viewModel.dismissCriticalError() } }
            )
        ) {
            Button("OK") {
                viewModel.dismissCriticalError()
            }
        } message: {
            Text(viewModel.criticalErrorMessage ?? "")
        }
        .alert(
            NSLocalizedString("文字起こし結果を置き換えますか？", comment: "Replace transcript confirmation title"),
            isPresented: $viewModel.confirmFileImport
        ) {
            Button(
                NSLocalizedString("置き換える", comment: "Replace transcript confirmation action"),
                action: viewModel.applyPendingFileImport
            )
            Button(NSLocalizedString("キャンセル", comment: "Cancel"), role: .cancel) {
                viewModel.cancelPendingFileImport()
            }
        } message: {
            Text(
                NSLocalizedString(
                    "新しいファイルを選ぶと、現在の文字起こし結果（未保存の編集を含む）は失われます。",
                    comment: "Replace transcript confirmation message"
                )
            )
        }
        .sheet(isPresented: $showingSettings) {
            SettingsView(
                settings: settings,
                isBusy: viewModel.isBusy,
                canDownloadSelectedModel: viewModel.canDownloadSelectedModel,
                isModelDownloaded: viewModel.isModelDownloaded,
                onDownloadSelectedModel: viewModel.downloadSelectedModel,
                onDeleteSelectedModel: viewModel.deleteSelectedModel,
                onDiskUsage: viewModel.modelDiskUsageText,
                onRefreshDiskUsage: viewModel.refreshModelDiskUsage,
                modelsRevision: viewModel.downloadedModelIDs.count,
                onModelsCleared: viewModel.refreshModelAvailability,
                onImportsCleared: viewModel.handleImportsCleared,
                onCopyDiagnostics: copyDiagnostics,
                appStorage: appStorage
            )
        }
        .sheet(isPresented: $showingHistory) {
            HistorySheet(makeSearchModel: makeHistorySearchViewModel)
        }
        .overlay(alignment: .top) {
            if let toast = viewModel.toast {
                ToastView(message: toast)
                    .padding(.top, DesignTokens.Spacing.controlSpacing)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: viewModel.toast)
        .focusedSceneValue(\.transcriptionActions, TranscriptionActionsValue(
            canStart: viewModel.canStartTranscription,
            startTranscription: viewModel.startTranscription,
            canCancel: viewModel.canCancel,
            cancelTranscription: viewModel.cancelCurrentOperation,
            cancelMenuTitle: viewModel.cancelMenuTitle,
            canCopy: viewModel.canCopyTranscript,
            copyTranscript: viewModel.copyTranscript,
            canOpenFile: !viewModel.isBusy,
            openFile: openFilePanel
        ))
    }

    private var inputSection: some View {
        VStack(spacing: DesignTokens.Spacing.sectionSpacing) {
            toolbar
            if viewModel.inlineErrorMessage != nil {
                InlineErrorBanner(
                    title: viewModel.inlineErrorTitle,
                    message: viewModel.inlineErrorMessage ?? "",
                    canRetry: viewModel.canRetryError,
                    onRetry: viewModel.retryLastAction,
                    onDismiss: viewModel.dismissInlineError
                )
            }
            FileDropView(
                supportedExtensions: settings.supportedExtensions,
                selectedFile: viewModel.selectedFile,
                onFileSelected: viewModel.selectFile(url:preferredFileName:),
                audioImportService: audioImportService,
                isBusy: viewModel.isBusy,
                externalSelectionGeneration: externalSelectionGeneration
            )
            if let guidance = viewModel.modelDownloadGuidance {
                ModelDownloadGuidanceBanner(
                    message: guidance,
                    onDownload: viewModel.downloadSelectedModel
                )
            }
        }
        .padding(.horizontal, DesignTokens.Spacing.horizontalPadding)
        .padding(.top, DesignTokens.Spacing.topPadding)
        .padding(.bottom, DesignTokens.Spacing.bottomPadding)
    }

    private var resultSection: some View {
        TranscriptEditorView(
            text: $viewModel.transcriptText,
            isEditable: viewModel.uiState == .done || viewModel.hasTranscript,
            isBusy: viewModel.isBusy,
            segments: viewModel.displaySegments,
            playingSegmentID: viewModel.playingSegmentID,
            playbackPositionText: viewModel.playbackPositionText,
            isEditing: $viewModel.isEditingTranscript,
            onSegmentTap: viewModel.playSegment,
            onSegmentTextChange: viewModel.updateSegmentText,
            onCopy: viewModel.copyTranscript,
            onSegmentPause: viewModel.pausePlayback,
            onSegmentResume: viewModel.resumePlayback,
            isSegmentPaused: viewModel.isSegmentPaused,
            onStopPlayback: viewModel.stopPlayback,
            needsModelDownload: viewModel.shouldShowModelDownloadButton,
            onTranscriptTextChange: viewModel.updateTranscriptText,
            isTextEmpty: viewModel.isTranscriptTextEmpty,
            editingSegmentID: viewModel.activeSegmentDraftID,
            editingSegmentText: viewModel.activeSegmentDraftText
        )
        .frame(maxHeight: .infinity)
        .padding(.horizontal, DesignTokens.Spacing.horizontalPadding)
        .padding(.bottom, DesignTokens.Spacing.bottomPadding)
    }

    private var footerSection: some View {
        VStack(spacing: 0) {
            Divider()
                .overlay(DesignTokens.Colors.border(colorScheme, increasedContrast: colorSchemeContrast == .increased))

            StatusBarView(
                uiState: viewModel.uiState,
                progress: viewModel.progressDisplay,
                canCancel: viewModel.canCancel,
                cancelAccessibilityLabel: viewModel.cancelActionAccessibilityLabel,
                cancelHelp: viewModel.cancelActionHelp,
                onCancel: viewModel.cancelCurrentOperation
            )
            .padding(.horizontal, DesignTokens.Spacing.horizontalPadding)
            .padding(.vertical, DesignTokens.Spacing.footerVerticalPadding)
            .frame(minHeight: 44)

            Text(
                NSLocalizedString(
                    "音声は端末内で処理されます。通信はモデルダウンロード時のみです。",
                    comment: "On-device processing privacy notice"
                )
            )
            .font(.caption2)
            .foregroundStyle(.secondary)
            .multilineTextAlignment(.center)
            .padding(.horizontal, DesignTokens.Spacing.horizontalPadding)
            .padding(.bottom, DesignTokens.Spacing.footerVerticalPadding)
            .accessibilityLabel(
                NSLocalizedString(
                    "音声は端末内で処理されます。通信はモデルダウンロード時のみです。",
                    comment: "On-device processing privacy notice"
                )
            )
        }
    }

    private var toolbar: some View {
        VStack(spacing: DesignTokens.Spacing.sectionSpacing) {
            settingsToolbarRow

            Divider()

            actionToolbarRow
        }
    }

    private var settingsToolbarRow: some View {
        HStack(spacing: DesignTokens.Spacing.controlSpacing) {
            Button {
                showingHistory = true
            } label: {
                Label("履歴", systemImage: "clock")
            }
            .buttonStyle(.bordered)
            .disabled(viewModel.isBusy)
            .accessibilityLabel("履歴")

            Button {
                showingSettings = true
            } label: {
                Label("設定", systemImage: "gearshape")
            }
            .buttonStyle(.bordered)
            .disabled(viewModel.isBusy)
            .accessibilityLabel("設定")
            .accessibilityHint("モデルや言語の設定を開きます")

            if viewModel.shouldShowModelDownloadButton {
                Button {
                    viewModel.downloadSelectedModel()
                } label: {
                    Label(
                        viewModel.isDownloadingModel
                            ? NSLocalizedString("ダウンロード中…", comment: "Downloading model button")
                            : NSLocalizedString("モデルをダウンロード", comment: "Download model button"),
                        systemImage: viewModel.isDownloadingModel
                            ? "arrow.down.circle.fill"
                            : "arrow.down.circle"
                    )
                }
                .buttonStyle(.bordered)
                .disabled(!viewModel.canDownloadSelectedModel)
                .help(
                    viewModel.modelDownloadDisabledReason
                        ?? NSLocalizedString("選択中のモデルをダウンロード", comment: "Download model help")
                )
                .accessibilityLabel(
                    viewModel.isDownloadingModel
                        ? NSLocalizedString("モデルをダウンロード中", comment: "Downloading model accessibility label")
                        : NSLocalizedString("モデルをダウンロード", comment: "Download model button")
                )
                .accessibilityHint("選択中の文字起こしモデルをダウンロードします")
            }

            Spacer(minLength: 0)
        }
    }

    private var actionToolbarRow: some View {
        HStack(spacing: DesignTokens.Spacing.controlSpacing) {
            Spacer(minLength: 0)

            Menu("エクスポート") {
                ForEach(ExportFormat.allCases) { format in
                    Button {
                        viewModel.exportTranscript(format: format)
                    } label: {
                        if format == settings.defaultExportFormat {
                            Label(format.displayName, systemImage: "checkmark")
                        } else {
                            Text(format.displayName)
                        }
                    }
                }
            }
            .buttonStyle(.bordered)
            .disabled(!viewModel.canExport)
            .accessibilityLabel("文字起こし結果をエクスポート")
            .accessibilityHint("テキスト、SRT、VTT などの形式で書き出します")

            VStack(alignment: .trailing, spacing: 4) {
                if !viewModel.canStartTranscription, let reason = viewModel.startTranscriptionDisabledReason {
                    Text(reason)
                        .font(.caption)
                        .foregroundStyle(.secondary)
                        .accessibilityLabel(reason)
                }
                Button("文字起こしを開始") {
                    viewModel.startTranscription()
                }
                .buttonStyle(.borderedProminent)
                .controlSize(.large)
                .disabled(!viewModel.canStartTranscription)
                .keyboardShortcut(.return, modifiers: [.command])
                .help(
                    viewModel.startTranscriptionDisabledReason
                        ?? NSLocalizedString("文字起こしを開始（⌘↩）", comment: "Start transcription shortcut help")
                )
                .accessibilityLabel("文字起こしを開始")
                .accessibilityHint("選択した音声ファイルの文字起こしを開始します")
            }
        }
    }
    private func openFilePanel() {
        guard !viewModel.isBusy else { return }
        let panel = NSOpenPanel()
        panel.allowsMultipleSelection = false
        panel.canChooseDirectories = false
        panel.canChooseFiles = true
        panel.allowedContentTypes = contentTypesForPicker()
        if panel.runModal() == .OK, let url = panel.url {
            externalSelectionGeneration += 1
            viewModel.selectFile(url: url, preferredFileName: nil)
        }
    }

    private func contentTypesForPicker() -> [UTType] {
        SupportedAudioTypes.allowedContentTypes(for: settings.supportedExtensions)
    }
}

private struct InlineErrorBanner: View {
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

private struct ModelDownloadGuidanceBanner: View {
    let message: String
    let onDownload: () -> Void
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "arrow.down.circle")
                .foregroundStyle(Color.accentColor)
            Text(message)
                .font(.footnote)
                .foregroundStyle(.secondary)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 8)
            Button(
                NSLocalizedString("モデルをダウンロード", comment: "Download model button"),
                action: onDownload
            )
            .buttonStyle(.bordered)
            .controlSize(.small)
        }
        .padding(10)
        .background(
            reduceTransparency ? AnyShapeStyle(DesignTokens.Colors.opaqueSurface) : AnyShapeStyle(.regularMaterial),
            in: RoundedRectangle(cornerRadius: DesignTokens.Corner.card, style: .continuous)
        )
        .overlay {
            RoundedRectangle(cornerRadius: DesignTokens.Corner.card, style: .continuous)
                .strokeBorder(Color.accentColor.opacity(0.35), lineWidth: 1)
        }
        .accessibilityElement(children: .contain)
    }
}

private struct HistorySheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var searchModel: HistorySearchViewModel
    @State private var query: String = ""

    init(makeSearchModel: @escaping () -> HistorySearchViewModel) {
        _searchModel = StateObject(wrappedValue: makeSearchModel())
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("文字起こし履歴")
                    .font(.title2.bold())
                Spacer()
                Button("閉じる") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }

            TextField("全文・ファイル名で検索", text: $query)
                .textFieldStyle(.roundedBorder)

            if searchModel.showsEmptyState {
                Text(HistorySheetEmptyState.message(for: query))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 40)
            } else if searchModel.items.isEmpty {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 40)
            } else {
                List(searchModel.items) { item in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(item.sourceFileName)
                            .font(.headline)
                        HStack(spacing: 8) {
                            Text(item.createdAt.formatted(date: .abbreviated, time: .shortened))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                            if let language = item.language {
                                Text(language)
                                    .font(.caption)
                                    .foregroundStyle(.secondary)
                            }
                        }
                        Text(item.fullText)
                            .font(.callout)
                            .lineLimit(3)
                    }
                }
            }
        }
        .padding(24)
        .frame(minWidth: 480, minHeight: 360)
        .task(id: query) {
            await searchModel.search(query: query)
        }
    }
}

enum HistorySheetEmptyState {
    static func message(for query: String) -> String {
        if query.isEmpty {
            return NSLocalizedString(
                "履歴はまだありません。",
                comment: "No transcription history yet"
            )
        }
        return NSLocalizedString(
            "該当する履歴がありません。",
            comment: "No matching history search results"
        )
    }
}
