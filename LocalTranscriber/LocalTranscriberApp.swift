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
    /// 一時音声と旧 checkpoint の起動 cleanup。文字起こし開始前にだけ待つ。
    let startupCleanupTask: Task<Void, Never>

    static func makeDefault(startupCleanupTask: Task<Void, Never>) -> SharedDependencies {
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
            sleepClock: ContinuousSleepClock(),
            startupCleanupTask: startupCleanupTask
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
        var transcriber: any Transcriber = WhisperKitTranscriber(appConfig: config)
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
            sleepClock: sleepClock,
            startupCleanup: {
                await startupCleanupTask.value
            },
            appConfig: config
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
        // ディレクトリ作成と旧バージョン由来データの cleanup は起動描画をブロックしないよう
        // バックグラウンドで行い、文字起こし開始前にプライバシー上の掃除だけ完了を待つ。
        // 起動時のファイル操作は共通の準備タスクを待ち、ディレクトリ未作成の状態へアクセスしない。
        let directoryPreparationTask = Task(priority: .utility) {
            await offMainActor {
                AppDirectories.ensureDirectoriesExist()
            }
        }
        let startupCleanupTask = Task(priority: .utility) {
            await directoryPreparationTask.value
            let cleanupResults = await offMainActor {
                (
                    legacyCheckpoint: AppDirectories.cleanupLegacyCheckpointData(),
                    transientAudio: AppDirectories.cleanupTransientAudioData()
                )
            }
            if !cleanupResults.legacyCheckpoint || !cleanupResults.transientAudio {
                AppLogger.error(
                    "Transient audio or legacy checkpoint cleanup failed",
                    logger: AppLogger.fileAccess
                )
            }
        }
        let sharedDependencies = SharedDependencies.makeDefault(startupCleanupTask: startupCleanupTask)
        _updateChecker = StateObject(
            wrappedValue: UpdateCheckViewModel(
                updateChecker: sharedDependencies.updateCheckService,
                settings: sharedDependencies.settings,
                systemActions: sharedDependencies.systemActions
            )
        )
        self.sharedDependencies = sharedDependencies
        // Imports/ に残った古い一時ファイルや完了済み音声を自動クリーンアップする。
        // 起動処理をブロックしないようバックグラウンドで実行する。
        Task(priority: .utility) {
            await directoryPreparationTask.value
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
        #if DEBUG
            if !AppConfig.shared.validationErrors.isEmpty {
                assertionFailure("AppConfig validation failed")
            }
        #endif

        let historyStore = sharedDependencies.historyStore
        terminationObserver = NotificationCenter.default.addObserver(
            forName: NSApplication.willTerminateNotification,
            object: nil,
            queue: nil
        ) { _ in
            // 復旧データは完了結果の緊急用コピーで、通常は履歴にも残る。
            // 正常終了を未復元データの暗黙の破棄とみなし、次回起動で誤って復旧アラートを出さないようにする。
            historyStore.clearTemporary()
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
