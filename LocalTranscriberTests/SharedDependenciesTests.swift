import XCTest

@testable import LocalTranscriber

@MainActor
final class SharedDependenciesTests: XCTestCase {
    private var temporaryRoot: URL!

    override func setUpWithError() throws {
        temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryRoot)
    }

    func testWindowViewModelsUseInjectedFileAccess() {
        let fileAccess = SecurityScopedFileAccess()
        let dependencies = SharedDependencies(
            fileAccess: fileAccess,
            settings: AppSettings(),
            updateCheckService: UpdateCheckService(),
            systemActions: SpySystemActions(),
            historyStore: HistoryStore(historyRoot: temporaryRoot),
            appStorage: AppDirectoriesStorageManager(),
            sleepClock: ContinuousSleepClock(),
            startupCleanupTask: Task {}
        )
        let firstViewModel = dependencies.makeMainWindowViewModel()
        let secondViewModel = dependencies.makeMainWindowViewModel()

        XCTAssertTrue(injectedFileAccess(in: firstViewModel) === fileAccess)
        XCTAssertTrue(injectedFileAccess(in: secondViewModel) === fileAccess)
    }

    func testWindowViewModelsShareInjectedSettings() throws {
        let suiteName = "SharedDependenciesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let settings = AppSettings(defaults: defaults)
        let targetModel = try XCTUnwrap(settings.models.first { $0.id != settings.selectedModelID })
        let dependencies = SharedDependencies(
            fileAccess: SecurityScopedFileAccess(),
            settings: settings,
            updateCheckService: UpdateCheckService(),
            systemActions: SpySystemActions(),
            historyStore: HistoryStore(historyRoot: temporaryRoot),
            appStorage: AppDirectoriesStorageManager(),
            sleepClock: ContinuousSleepClock(),
            startupCleanupTask: Task {}
        )
        let firstViewModel = dependencies.makeMainWindowViewModel()
        let secondViewModel = dependencies.makeMainWindowViewModel()
        XCTAssertFalse(firstViewModel === secondViewModel)

        let audioURL = temporaryRoot.appendingPathComponent("sample.wav")
        XCTAssertTrue(FileManager.default.createFile(atPath: audioURL.path, contents: Data(count: 64)))
        settings.selectedModelID = targetModel.id

        for viewModel in [firstViewModel, secondViewModel] {
            viewModel.selectedFile = AudioFileInfo(
                url: audioURL,
                fileName: audioURL.lastPathComponent,
                fileExtension: "wav",
                fileSizeBytes: 64
            )
            viewModel.refreshSelectedFileAvailability()
            viewModel.downloadedModelIDs = [targetModel.id]
            XCTAssertTrue(
                viewModel.canStartTranscription,
                "composition root が注入した settings の変更が window ごとの ViewModel へ共有されること"
            )
        }
    }

    func testCopyDiagnosticsUsesInjectedSystemActions() {
        let systemActions = SpySystemActions()
        let dependencies = SharedDependencies(
            fileAccess: SecurityScopedFileAccess(),
            settings: AppSettings(),
            updateCheckService: UpdateCheckService(),
            systemActions: systemActions,
            historyStore: HistoryStore(historyRoot: temporaryRoot),
            appStorage: AppDirectoriesStorageManager(),
            sleepClock: ContinuousSleepClock(),
            startupCleanupTask: Task {}
        )

        dependencies.copyDiagnostics()

        XCTAssertEqual(systemActions.copiedTexts, [AppDiagnostics.summary(models: dependencies.settings.models)])
    }

    func testWindowViewModelWaitsForInjectedStartupCleanupTask() async {
        let cleanupCalls = DownloadAttemptBox()
        let cleanupTask = Task {
            _ = cleanupCalls.increment()
        }
        let dependencies = SharedDependencies(
            fileAccess: SecurityScopedFileAccess(),
            settings: AppSettings(),
            updateCheckService: UpdateCheckService(),
            systemActions: SpySystemActions(),
            historyStore: HistoryStore(historyRoot: temporaryRoot),
            appStorage: AppDirectoriesStorageManager(),
            sleepClock: ContinuousSleepClock(),
            startupCleanupTask: cleanupTask
        )

        let viewModel = dependencies.makeMainWindowViewModel()
        await viewModel.startupCleanup()

        XCTAssertEqual(cleanupCalls.value, 1)
    }

    private func injectedFileAccess(in viewModel: MainWindowViewModel) -> SecurityScopedFileAccess? {
        Mirror(reflecting: viewModel).children.first { $0.label == "fileAccess" }?.value as? SecurityScopedFileAccess
    }
}
