import SwiftUI

@MainActor
struct SharedDependencies {
    let fileAccess: SecurityScopedFileAccess
    let settings: AppSettings
    let updateCheckService: any UpdateChecking

    init(
        fileAccess: SecurityScopedFileAccess,
        settings: AppSettings,
        updateCheckService: any UpdateChecking
    ) {
        self.fileAccess = fileAccess
        self.settings = settings
        self.updateCheckService = updateCheckService
    }

    static func makeDefault() -> SharedDependencies {
        SharedDependencies(
            fileAccess: SecurityScopedFileAccess(),
            settings: AppSettings(),
            updateCheckService: UpdateCheckService()
        )
    }

    func makeMainWindowViewModel() -> MainWindowViewModel {
        MainWindowViewModel(
            fileAccess: fileAccess,
            settings: settings
        )
    }
}

@main
struct LocalTranscriberApp: App {
    private let sharedDependencies: SharedDependencies
    @StateObject private var updateChecker: UpdateCheckViewModel

    @MainActor
    init() {
        let sharedDependencies = SharedDependencies.makeDefault()
        self.sharedDependencies = sharedDependencies
        _updateChecker = StateObject(
            wrappedValue: UpdateCheckViewModel(
                updateChecker: sharedDependencies.updateCheckService,
                settings: sharedDependencies.settings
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
        Task.detached(priority: .utility) {
            do {
                try AudioImportService().cleanupExpiredImports()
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
    }

    var body: some Scene {
        WindowGroup("Transnote") {
            MainWindowView(
                makeViewModel: { sharedDependencies.makeMainWindowViewModel() },
                settings: sharedDependencies.settings,
                updateChecker: updateChecker
            )
        }
        .defaultSize(width: 800, height: 680)
        .commands {
            TranscriptionCommands(checkForUpdate: updateChecker.checkNow)
        }
    }
}
