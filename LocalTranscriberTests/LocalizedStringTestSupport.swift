import Foundation
@testable import LocalTranscriber

/// Resolves a localization key from the app bundle that owns `Localizable.xcstrings`.
/// Bare `NSLocalizedString` in unit tests uses `Bundle.main` (the test bundle).
func L(_ key: String, comment: String = "") -> String {
    NSLocalizedString(key, bundle: Bundle(for: MainWindowViewModel.self), comment: comment)
}

/// テストが対象外の依存まで個別に組み立てなくて済むよう、production の必須依存をまとめて注入する。
@MainActor
func makeTestMainWindowViewModel(
    transcriber: any Transcriber = WhisperKitTranscriber(),
    audioFileService: any AudioFileValidating = AudioFileService(),
    audioImportService: any AudioImporting = AudioImportService(),
    exportService: any TranscriptExporting = ExportService(),
    fileAccess: any SecurityScopedFileAccessing = SecurityScopedFileAccess(),
    savePanelPresenter: any SavePanelPresenting = NSSavePanelPresenter(),
    settings: (any AppSettingsProviding)? = nil,
    modelAvailability: (any ModelAvailabilityChecking)? = nil,
    modelDownloadService: (any ModelDownloading)? = nil,
    audioPlayer: (any AudioPlaying)? = nil,
    historyStore: any TranscriptHistoryStoring = HistoryStore(),
    fileExistsChecker: @escaping (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
    audioDurationLoader: any AudioDurationLoading = AVAudioDurationLoader(),
    systemActions: any SystemActionPerforming = AppKitSystemActions()
) -> MainWindowViewModel {
    let resolvedSettings: any AppSettingsProviding = settings ?? AppSettings()
    let resolvedAvailability: any ModelAvailabilityChecking = modelAvailability ?? ModelAvailabilityService()
    let resolvedAudioPlayer: any AudioPlaying = audioPlayer ?? AudioPlayerService()
    let resolvedDownloadService: any ModelDownloading
    if let modelDownloadService {
        resolvedDownloadService = modelDownloadService
    } else if let concreteAvailability = resolvedAvailability as? ModelAvailabilityService {
        resolvedDownloadService = ModelDownloadService(modelAvailability: concreteAvailability)
    } else {
        resolvedDownloadService = ModelDownloadService()
    }

    return MainWindowViewModel(
        transcriber: transcriber,
        audioFileService: audioFileService,
        audioImportService: audioImportService,
        exportService: exportService,
        fileAccess: fileAccess,
        savePanelPresenter: savePanelPresenter,
        settings: resolvedSettings,
        modelAvailability: resolvedAvailability,
        modelDownloadService: resolvedDownloadService,
        audioPlayer: resolvedAudioPlayer,
        historyStore: historyStore,
        fileExistsChecker: fileExistsChecker,
        audioDurationLoader: audioDurationLoader,
        systemActions: systemActions
    )
}
