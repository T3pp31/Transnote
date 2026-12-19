import Foundation

@testable import LocalTranscriber

/// Resolves a localization key from the app bundle that owns `Localizable.xcstrings`.
/// Bare `NSLocalizedString` in unit tests uses `Bundle.main` (the test bundle).
func L(_ key: String, comment: String = "") -> String {
    NSLocalizedString(key, bundle: Bundle(for: MainWindowViewModel.self), comment: comment)
}

@MainActor
final class SpySystemActions: SystemActionPerforming, @unchecked Sendable {
    private(set) var copiedTexts: [String] = []
    private(set) var openedURLs: [URL] = []
    private(set) var revealedURLs: [URL] = []

    func copyText(_ text: String) {
        copiedTexts.append(text)
    }

    func open(_ url: URL) {
        openedURLs.append(url)
    }

    func revealFile(at url: URL) {
        revealedURLs.append(url)
    }
}

/// テストが対象外の依存まで個別に組み立てなくて済むよう、production の必須依存をまとめて注入する。
@MainActor
func makeTestMainWindowViewModel(
    transcriber: any Transcriber = WhisperKitTranscriber(),
    audioFileService: any AudioFileValidating = AudioFileService(),
    audioImportService: any AudioImporting = AudioImportService(),
    exportService: any TranscriptExporting = ExportService(),
    fileAccess: any SecurityScopedFileAccessing = SecurityScopedFileAccess(),
    savePanelPresenter: (any SavePanelPresenting)? = nil,
    settings: (any AppSettingsProviding)? = nil,
    modelAvailability: ModelAvailabilityService? = nil,
    modelDownloadService: (any ModelDownloading)? = nil,
    audioPlayer: (any AudioPlaying)? = nil,
    historyStore: any TranscriptHistoryStoring = HistoryStore(),
    fileExistsChecker: @escaping (String) -> Bool = { FileManager.default.fileExists(atPath: $0) },
    audioDurationLoader: any AudioDurationLoading = AVAudioDurationLoader(),
    systemActions: (any SystemActionPerforming)? = nil,
    sleepClock: any SleepClock = ContinuousSleepClock(),
    startupCleanup: @escaping @Sendable () async -> Void = {},
    appConfig: AppConfig = AppConfig(dictionary: ["ProgressUpdateThrottleNanoseconds": 0])
) -> MainWindowViewModel {
    let resolvedSavePanelPresenter: any SavePanelPresenting = savePanelPresenter ?? NSSavePanelPresenter()
    let resolvedSystemActions: any SystemActionPerforming = systemActions ?? AppKitSystemActions()
    let resolvedSettings: any AppSettingsProviding = settings ?? AppSettings()
    let resolvedAvailability = modelAvailability ?? ModelAvailabilityService()
    let resolvedAudioPlayer: any AudioPlaying = audioPlayer ?? AudioPlayerService()
    let resolvedDownloadService: any ModelDownloading
    if let modelDownloadService {
        resolvedDownloadService = modelDownloadService
    } else {
        resolvedDownloadService = ModelDownloadService(modelAvailability: resolvedAvailability, sleepClock: sleepClock)
    }

    return MainWindowViewModel(
        transcriber: transcriber,
        audioFileService: audioFileService,
        audioImportService: audioImportService,
        exportService: exportService,
        fileAccess: fileAccess,
        savePanelPresenter: resolvedSavePanelPresenter,
        settings: resolvedSettings,
        modelAvailability: resolvedAvailability,
        modelDownloadService: resolvedDownloadService,
        audioPlayer: resolvedAudioPlayer,
        historyStore: historyStore,
        fileExistsChecker: fileExistsChecker,
        audioDurationLoader: audioDurationLoader,
        systemActions: resolvedSystemActions,
        sleepClock: sleepClock,
        startupCleanup: startupCleanup,
        appConfig: appConfig
    )
}
