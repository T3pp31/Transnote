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
    private let forceReduceMotion: Bool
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
        becameActivePublisher: AnyPublisher<Void, Never>,
        forceReduceMotion: Bool = false
    ) {
        _viewModel = StateObject(wrappedValue: makeViewModel())
        _settings = ObservedObject(wrappedValue: settings)
        _updateChecker = ObservedObject(wrappedValue: updateChecker)
        self.audioImportService = audioImportService
        self.copyDiagnostics = copyDiagnostics
        self.makeHistorySearchViewModel = makeHistorySearchViewModel
        self.appStorage = appStorage
        self.becameActivePublisher = becameActivePublisher
        self.forceReduceMotion = forceReduceMotion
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
            Task {
                recoveryTranscript = await viewModel.temporaryTranscriptForRecovery()
            }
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
                    viewModel.restoreTranscriptAndClearTemporary(transcript)
                }
                recoveryTranscript = nil
            }
            .accessibilityIdentifier(AccessibilityID.recoveryRestoreButton)
            Button("破棄", role: .destructive) {
                viewModel.clearTemporaryTranscript()
                recoveryTranscript = nil
            }
            .accessibilityIdentifier(AccessibilityID.recoveryDiscardButton)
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
            HistorySheet(
                makeSearchModel: makeHistorySearchViewModel,
                needsRestoreConfirmation: !viewModel.isTranscriptTextEmpty,
                onRestore: { transcript in
                    viewModel.restoreTranscriptAndClearTemporary(transcript)
                    showingHistory = false
                }
            )
        }
        .overlay(alignment: .top) {
            if let toast = viewModel.toast {
                ToastView(message: toast)
                    .padding(.top, DesignTokens.Spacing.controlSpacing)
            }
        }
        .animation(.easeInOut(duration: 0.25), value: viewModel.toast)
        .focusedSceneValue(
            \.transcriptionActions,
            TranscriptionActionsValue(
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
                onFileSelected: { url, preferredFileName, cleanupOnCancelURL in
                    viewModel.selectFile(
                        url: url,
                        preferredFileName: preferredFileName,
                        cleanupOnCancelURL: cleanupOnCancelURL
                    )
                },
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
            editingSegmentText: viewModel.activeSegmentDraftText,
            forceReduceMotion: forceReduceMotion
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
                onCancel: viewModel.cancelCurrentOperation,
                forceReduceMotion: forceReduceMotion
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
            .accessibilityIdentifier(AccessibilityID.historyButton)

            Button {
                showingSettings = true
            } label: {
                Label("設定", systemImage: "gearshape")
            }
            .buttonStyle(.bordered)
            .disabled(viewModel.isBusy)
            .accessibilityLabel("設定")
            .accessibilityHint("モデルや言語の設定を開きます")
            .accessibilityIdentifier(AccessibilityID.settingsButton)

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
            .accessibilityIdentifier(AccessibilityID.exportMenu)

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
                .accessibilityIdentifier(AccessibilityID.startTranscriptionButton)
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
