import SwiftUI

@MainActor
final class MainWindowViewModel: ObservableObject {
    @Published var uiState: TranscriptionUIState = .idle
    @Published var progressDisplay: TranscriptionProgressDisplay = .idle()
    @Published var selectedFile: AudioFileInfo? {
        didSet {
            refreshSelectedFileAvailability()
        }
    }
    /// SwiftUI body の再評価ごとに同期 fileExists を呼ばないよう、選択ファイルの存在確認結果を保持する。
    @Published private(set) var isSelectedFileAvailable = false

    private var documentState = DocumentState()
    private var playbackState = PlaybackState()
    var feedbackState = FeedbackState()

    struct ToastAction {
        let id: UUID
        let label: String
        let handler: @Sendable () -> Void
    }

    var toastAction: ToastAction?

    /// 表示中の本文。書き込みは全文編集として扱い、Transcript 保持中は `fullText` と `segments` へ同期する。
    var transcriptText: String {
        get {
            documentState.transcriptText
        }
        set {
            applyDocumentEvent(.updateFullText(newValue))
        }
    }

    var currentTranscript: Transcript? {
        documentState.currentTranscript
    }

    var baselineTranscriptText: String {
        get {
            documentState.baselineTranscriptText
        }
        set {
            applyDocumentEvent(.setBaselineTranscriptText(newValue))
        }
    }

    var playingSegmentID: UUID? {
        get {
            playbackState.segmentID
        }
        set {
            applyPlaybackEvent(.setSegmentID(newValue))
        }
    }

    var playbackPositionText: String {
        get {
            playbackState.positionText
        }
        set {
            applyPlaybackEvent(.setPositionText(newValue))
        }
    }

    var isSegmentPaused: Bool {
        get {
            playbackState.isPaused
        }
        set {
            applyPlaybackEvent(.setPaused(newValue))
        }
    }

    var isEditingTranscript: Bool {
        get {
            documentState.isEditingTranscript
        }
        set {
            applyDocumentEvent(.setEditingTranscript(newValue))
        }
    }

    var errorMessage: String? {
        feedbackState.errorMessage
    }

    var inlineErrorTitle: String? {
        feedbackState.inlineErrorTitle
    }

    var inlineErrorMessage: String? {
        feedbackState.inlineErrorMessage
    }

    var canRetryError: Bool {
        feedbackState.canRetryError
    }

    var criticalErrorTitle: String? {
        feedbackState.criticalErrorTitle
    }

    var criticalErrorMessage: String? {
        feedbackState.criticalErrorMessage
    }

    var toast: ToastMessage? {
        guard let toastState = feedbackState.toast else { return nil }
        var action: (label: String, handler: @Sendable () -> Void)?
        if let toastAction, toastAction.id == toastState.id {
            action = (label: toastAction.label, handler: toastAction.handler)
        }
        return ToastMessage(
            id: toastState.id,
            text: toastState.text,
            icon: toastState.icon,
            action: action
        )
    }

    @Published var downloadedModelIDs: Set<String> = []
    /// モデルごとの表示用ディスク使用量キャッシュ。SwiftUI body 評価中に同期走査しないために保持する。
    @Published var modelDiskUsageByID: [String: String] = [:]

    enum RecoverableAction: Equatable {
        case transcription
        case modelDownload
        case fileImport(url: URL, preferredFileName: String?)
        case export(format: ExportFormat)
    }

    enum ErrorContext {
        case fileImport(url: URL, preferredFileName: String?)
        case transcription
        case modelDownload
        case export(ExportFormat)
        case general
    }

    var lastRecoverableAction: RecoverableAction?
    var workflowState = WorkflowState()
    var transcriptionTask: Task<Void, Never>?
    var modelDownloadTask: Task<Void, Never>?
    var importTask: Task<Void, Never>?
    var exportTask: Task<Void, Never>?
    var currentTranscriptionID: UUID?
    var currentModelDownloadID: UUID?
    var currentImportID: UUID?
    var currentExportID: UUID?
    var modelDiskUsageTask: Task<Void, Never>?
    var modelPrewarmTask: Task<Void, Never>?
    var modelDiskUsageGeneration = 0
    var lastAnnouncedPhase: TranscriptionProgressPhase?
    var toastDismissTask: Task<Void, Never>?

    let transcriber: any Transcriber
    let audioFileService: any AudioFileValidating
    let audioImportService: any AudioImporting
    let exportService: any TranscriptExporting
    let fileAccess: any SecurityScopedFileAccessing
    let savePanelPresenter: any SavePanelPresenting
    let settings: any AppSettingsProviding
    let modelAvailability: any ModelAvailabilityChecking
    let modelDownloadService: any ModelDownloading
    let audioPlayer: any AudioPlaying
    let historyStore: any TranscriptHistoryStoring
    let fileExistsChecker: (String) -> Bool
    let audioDurationLoader: any AudioDurationLoading
    let systemActions: any SystemActionPerforming
    let sleepClock: any SleepClock
    let startupCleanup: @Sendable () async -> Void
    let appConfig: AppConfig

    init(
        transcriber: any Transcriber,
        audioFileService: any AudioFileValidating,
        audioImportService: any AudioImporting,
        exportService: any TranscriptExporting,
        fileAccess: any SecurityScopedFileAccessing,
        savePanelPresenter: any SavePanelPresenting,
        settings: any AppSettingsProviding,
        modelAvailability: any ModelAvailabilityChecking,
        modelDownloadService: any ModelDownloading,
        audioPlayer: any AudioPlaying,
        historyStore: any TranscriptHistoryStoring,
        fileExistsChecker: @escaping (String) -> Bool,
        audioDurationLoader: any AudioDurationLoading,
        systemActions: any SystemActionPerforming,
        sleepClock: any SleepClock,
        startupCleanup: @escaping @Sendable () async -> Void,
        appConfig: AppConfig = AppConfig()
    ) {
        self.transcriber = transcriber
        self.audioFileService = audioFileService
        self.audioImportService = audioImportService
        self.exportService = exportService
        self.fileAccess = fileAccess
        self.savePanelPresenter = savePanelPresenter
        self.settings = settings
        self.modelAvailability = modelAvailability
        self.modelDownloadService = modelDownloadService
        self.audioPlayer = audioPlayer
        self.historyStore = historyStore
        self.fileExistsChecker = fileExistsChecker
        self.audioDurationLoader = audioDurationLoader
        self.systemActions = systemActions
        self.sleepClock = sleepClock
        self.startupCleanup = startupCleanup
        self.appConfig = appConfig
        configureAudioPlayerCallbacks()
        refreshModelAvailability()
        prewarmSelectedModelIfNeeded()
    }

    private func configureAudioPlayerCallbacks() {
        audioPlayer.onPlaybackTimeUpdate = { [weak self] current, duration in
            Task { @MainActor in
                self?.updatePlaybackPosition(current: current, duration: duration)
            }
        }
    }

    /// 明示的なモデルダウンロード操作中かどうか。
    var isDownloadingModel: Bool {
        workflowState.activeOperation?.kind == .modelDownload
    }

    /// 音声ファイルの非同期取り込み中かどうか。
    var isImportingFile: Bool {
        workflowState.activeOperation?.kind == .importing
    }

    /// モデル削除中かどうか。削除はキャンセルできないため、他操作の開始だけを抑止する。
    var isDeletingModel: Bool {
        workflowState.activeOperation?.kind == .modelDeletion
    }

    var isBusy: Bool {
        workflowState.activeOperation != nil
    }

    func isActiveWorkflowOperation(_ kind: WorkflowOperationKind, id: UUID) -> Bool {
        workflowState.activeOperation == WorkflowOperation(kind: kind, id: id)
    }

    func applyWorkflowEvent(_ event: WorkflowEvent) -> WorkflowEffect {
        var nextState = workflowState
        let effect = WorkflowReducer.reduce(&nextState, event: event)
        switch effect {
        case .started, .finished, .cancelled:
            objectWillChange.send()
            workflowState = nextState
        case .rejectedBusy, .ignored:
            break
        }
        return effect
    }

    /// 選択中ファイルの存在確認結果を更新する。ファイル選択・取り込み完了・アプリ復帰・実行直前に呼ぶ。
    func refreshSelectedFileAvailability() {
        guard let selectedFile else {
            isSelectedFileAvailable = false
            return
        }
        isSelectedFileAvailable = fileExistsChecker(selectedFile.url.path)
    }

    /// 選択中のファイルが実在する場合だけ返す。body 評価時はキャッシュ済み状態のみを参照する。
    var existingSelectedFile: AudioFileInfo? {
        guard let selectedFile, isSelectedFileAvailable else {
            return nil
        }
        return selectedFile
    }

    var canCancel: Bool {
        isBusy && !isDeletingModel
    }

    var cancelActionAccessibilityLabel: String {
        if isImportingFile {
            return NSLocalizedString("取り込みをキャンセル", comment: "Cancel file import accessibility label")
        }
        if isDownloadingModel {
            return NSLocalizedString("ダウンロードをキャンセル", comment: "Cancel model download accessibility label")
        }
        return NSLocalizedString("文字起こしをキャンセル", comment: "Cancel transcription accessibility label")
    }

    var cancelActionHelp: String {
        if isImportingFile {
            return NSLocalizedString("取り込みをキャンセル（⌘.）", comment: "Cancel file import shortcut help")
        }
        if isDownloadingModel {
            return NSLocalizedString("ダウンロードをキャンセル（⌘.）", comment: "Cancel model download shortcut help")
        }
        return NSLocalizedString("文字起こしをキャンセル（⌘.）", comment: "Cancel transcription shortcut help")
    }

    var cancelMenuTitle: String {
        cancelActionAccessibilityLabel
    }

    var hasTranscript: Bool {
        documentState.hasTranscript
    }

    /// 表示用のセグメント配列。セグメント編集中も COW コピーを避けるためベース配列をそのまま返す。
    var displaySegments: [TranscriptSegment]? {
        documentState.displaySegments
    }

    var activeSegmentDraftID: UUID? {
        documentState.activeSegmentDraftID
    }

    var activeSegmentDraftText: String? {
        documentState.activeSegmentDraftText
    }

    /// `transcriptText.isEmpty` と同値だが、セグメント編集中に全文を再構築しない。
    var isTranscriptTextEmpty: Bool {
        documentState.isTranscriptTextEmpty
    }

    var canExport: Bool {
        documentState.hasTranscript && documentState.hasNonEmptyTranscriptText
    }

    var canCopyTranscript: Bool {
        canExport
    }

    static func hasPlayableSegments(in transcript: Transcript) -> Bool {
        DocumentReducer.hasPlayableSegments(in: transcript)
    }

    func applyDocumentEvent(_ event: DocumentEvent) {
        applyReducer(
            documentState,
            event: event,
            reducer: DocumentReducer.reduce,
            isChanged: { $0 == .changed },
            assign: { documentState = $0 }
        )
    }

    private func applyReducer<State, Event, Effect>(
        _ state: State,
        event: Event,
        reducer: (inout State, Event) -> Effect,
        isChanged: (Effect) -> Bool,
        assign: (State) -> Void
    ) {
        var nextState = state
        let effect = reducer(&nextState, event)
        guard isChanged(effect) else { return }
        objectWillChange.send()
        assign(nextState)
    }

    /// 進行中操作の終了・キャンセル後に、結果の有無へ対応する待機/完了表示へ戻す。
    func restoreIdleOrDoneState() {
        let hasResult = hasTranscript
        uiState = hasResult ? .done : .idle
        progressDisplay = hasResult ? .done() : .idle()
    }

    @Published var confirmFileImport = false
    @Published var pendingFileImport: (url: URL, preferredFileName: String?, cleanupOnCancelURL: URL?)?
    var isPendingTranscriptionRestart = false

    var hasExistingResult: Bool {
        (currentTranscript?.fullText ?? "")
            .trimmingCharacters(in: .whitespacesAndNewlines)
            .isEmpty == false
    }

    /// 編集モードで内容が元の文字起こしから変わっているかを表す。
    /// ウィンドウ終了・ファイル差し替え前に確認するための dirty 状態。
    var hasUnsavedChanges: Bool {
        guard hasTranscript else { return false }
        let normalizedEdited = transcriptText.trimmingCharacters(in: .whitespacesAndNewlines)
        let normalizedBaseline = baselineTranscriptText.trimmingCharacters(in: .whitespacesAndNewlines)
        return normalizedEdited != normalizedBaseline
    }

    /// 進行中の操作（ファイル取り込み・モデルダウンロード・文字起こし）に応じてキャンセルする。
    func cancelCurrentOperation() {
        if isImportingFile {
            cancelFileImport()
        } else if isDownloadingModel {
            cancelModelDownload()
        } else {
            cancelTranscription()
        }
    }

    func applyFeedbackEvent(_ event: FeedbackEvent) {
        applyReducer(
            feedbackState,
            event: event,
            reducer: FeedbackReducer.reduce,
            isChanged: { $0 == .changed },
            assign: { feedbackState = $0 }
        )
    }

    func applyPlaybackEvent(_ event: PlaybackEvent) {
        applyReducer(
            playbackState,
            event: event,
            reducer: PlaybackReducer.reduce,
            isChanged: { $0 == .changed },
            assign: { playbackState = $0 }
        )
    }

    func announcePhaseIfNeeded(_ phase: TranscriptionProgressPhase) {
        let majorPhases: Set<TranscriptionProgressPhase> = [
            .downloadingModel, .loadingModel, .transcribing, .finished,
        ]
        guard majorPhases.contains(phase), lastAnnouncedPhase != phase else { return }
        lastAnnouncedPhase = phase
        AccessibilityNotification.Announcement(phase.localizedDisplayName).post()
    }

}
