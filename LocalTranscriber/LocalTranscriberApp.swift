import AppKit
import Combine
import SwiftUI

@MainActor
struct SharedDependencies {
    let fileAccess: SecurityScopedFileAccess
    let settings: AppSettings
    let updateCheckService: any UpdateChecking
    let systemActions: any SystemActionPerforming
    /// 検索・保存でデコードキャッシュを共有するため、全ウィンドウで同一インスタンスを使う。
    let historyStore: HistoryStore
    let appStorage: any AppStorageManaging
    let sleepClock: any SleepClock

    static func makeDefault() -> SharedDependencies {
        let config = AppConfig.shared
        let userDefaults: UserDefaults
        #if DEBUG
            if UITestHarness.isEnabled {
                userDefaults = UITestHarness.makeUserDefaults()
            } else {
                userDefaults = .standard
            }
        #else
            userDefaults = .standard
        #endif
        return SharedDependencies(
            fileAccess: SecurityScopedFileAccess(defaults: userDefaults),
            settings: AppSettings(config: config, defaults: userDefaults),
            updateCheckService: UpdateCheckService(config: config, session: .shared, defaults: userDefaults),
            systemActions: AppKitSystemActions(),
            historyStore: HistoryStore(),
            appStorage: AppDirectoriesStorageManager(),
            sleepClock: ContinuousSleepClock()
        )
    }

    func copyDiagnostics() {
        systemActions.copyText(AppDiagnostics.summary(models: settings.models))
    }

    func makeAudioImportService() -> any AudioImporting {
        AudioImportService(maxImportFileSizeBytes: AppConfig.shared.maxImportFileSizeBytes)
    }

    func makeMainWindowViewModel() -> MainWindowViewModel {
        let config = AppConfig.shared
        let modelAvailability = ModelAvailabilityService()
        var transcriber: any Transcriber = WhisperKitTranscriber()
        var availabilityChecker: any ModelAvailabilityChecking = modelAvailability
        var savePanelPresenter: any SavePanelPresenting = NSSavePanelPresenter()
        var audioPlayer: any AudioPlaying = AudioPlayerService()
        #if DEBUG
            if let scenario = UITestHarness.scenario {
                transcriber = UITestHarness.makeTranscriber(scenario: scenario, sleepClock: sleepClock)
                availabilityChecker = UITestFakeModelAvailability()
                savePanelPresenter = UITestFakeSavePanelPresenter()
                // XCUITest は main queue の連続イベントを idle とみなせないため、
                // UI テストでは実音声再生を保ちつつ位置監視だけ低頻度にする。
                audioPlayer = AudioPlayerService(timeObserverInterval: 1.0)
            }
        #endif
        return MainWindowViewModel(
            transcriber: transcriber,
            audioFileService: AudioFileService(supportedExtensions: config.supportedExtensions),
            audioImportService: AudioImportService(maxImportFileSizeBytes: config.maxImportFileSizeBytes),
            exportService: ExportService(),
            fileAccess: fileAccess,
            savePanelPresenter: savePanelPresenter,
            settings: settings,
            modelAvailability: availabilityChecker,
            modelDownloadService: ModelDownloadService(modelAvailability: modelAvailability, sleepClock: sleepClock),
            audioPlayer: audioPlayer,
            historyStore: historyStore,
            fileExistsChecker: { FileManager.default.fileExists(atPath: $0) },
            audioDurationLoader: AVAudioDurationLoader(),
            systemActions: systemActions,
            sleepClock: sleepClock
        )
    }
}

@main
struct LocalTranscriberApp: App {
    private let sharedDependencies: SharedDependencies
    private let becameActivePublisher: AnyPublisher<Void, Never>
    /// アプリ終了まで observer を保持し、正常終了時だけ復旧データを無効化する。
    private let terminationObserver: NSObjectProtocol
    @StateObject private var updateChecker: UpdateCheckViewModel

    @MainActor
    init() {
        #if DEBUG
            UITestHarness.resetStateIfNeeded()
        #endif
        let sharedDependencies = SharedDependencies.makeDefault()
        self.sharedDependencies = sharedDependencies
        _updateChecker = StateObject(
            wrappedValue: UpdateCheckViewModel(
                updateChecker: sharedDependencies.updateCheckService,
                settings: sharedDependencies.settings,
                systemActions: sharedDependencies.systemActions
            )
        )

        AppDirectories.ensureDirectoriesExist()
        // 旧版が残した途中本文チェックポイントと、クラッシュ時に残った音声チャンクを起動時に除去する。
        // 起動直後にユーザーが文字起こしを開始する前に完了させる必要があるため、ここだけ同期実行する。
        // 通常は空ディレクトリの列挙だけで終わり、クラッシュ後の残存がある場合だけ削除コストが増える。
        let legacyCheckpointCleanupSucceeded = AppDirectories.cleanupLegacyCheckpointData()
        let transientAudioCleanupSucceeded = AppDirectories.cleanupTransientAudioData()
        if !legacyCheckpointCleanupSucceeded || !transientAudioCleanupSucceeded {
            AppLogger.error(
                "Transient audio or legacy checkpoint cleanup failed",
                logger: AppLogger.fileAccess
            )
        }
        // Imports/ に残った古い一時ファイルや完了済み音声を自動クリーンアップする。
        // 起動処理をブロックしないようバックグラウンドで実行する。
        Task(priority: .utility) {
            do {
                try await offMainActor {
                    try AudioImportService().cleanupExpiredImports()
                }
            } catch {
                AppLogger.error(
                    "Expired imports cleanup failed: \(error)",
                    logger: AppLogger.fileAccess
                )
            }
        }

        // 設定不整合（defaultModelID 等が Models に無い等）を起動時に検出してログへ出力する。
        for error in AppConfig.shared.validationErrors {
            AppLogger.error("AppConfig validation: \(error)", logger: AppLogger.general)
        }

        let historyStore = sharedDependencies.historyStore
        let launchRecoveryTranscriptID = historyStore.loadTemporary()?.id
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: nil
        ) { _ in
            // 起動時に存在した復旧データはユーザーが復元/破棄を選ぶまで残し、
            // 今回のセッションで作られた完了済みデータだけを正常終了時に無効化する。
            if historyStore.loadTemporary()?.id != launchRecoveryTranscriptID {
                historyStore.clearTemporary()
            }
        }

        becameActivePublisher = NotificationCenter.default
            .publisher(for: NSApplication.didBecomeActiveNotification)
            .map { _ in () }
            .eraseToAnyPublisher()
    }

    private var forceReduceMotionForUITest: Bool {
        #if DEBUG
            return UITestHarness.isEnabled
        #else
            return false
        #endif
    }

    var body: some Scene {
        WindowGroup("Transnote") {
            MainWindowView(
                makeViewModel: {
                    let viewModel = sharedDependencies.makeMainWindowViewModel()
                    #if DEBUG
                        UITestHarness.applyScenarioIfNeeded(
                            viewModel: viewModel,
                            historyStore: sharedDependencies.historyStore
                        )
                    #endif
                    return viewModel
                },
                settings: sharedDependencies.settings,
                updateChecker: updateChecker,
                audioImportService: sharedDependencies.makeAudioImportService(),
                copyDiagnostics: sharedDependencies.copyDiagnostics,
                makeHistorySearchViewModel: {
                    HistorySearchViewModel(
                        historyStore: sharedDependencies.historyStore,
                        waitForDebounce: {
                            try await sharedDependencies.sleepClock.sleep(
                                nanoseconds: AppConfig.shared.historySearchDebounceNanoseconds
                            )
                        }
                    )
                },
                appStorage: sharedDependencies.appStorage,
                becameActivePublisher: becameActivePublisher,
                forceReduceMotion: forceReduceMotionForUITest
            )
        }
        .defaultSize(width: 800, height: 680)
        .commands {
            TranscriptionCommands(checkForUpdate: updateChecker.checkNow)
        }
    }
}
