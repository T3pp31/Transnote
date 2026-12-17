import XCTest

@testable import LocalTranscriber

@MainActor
final class MainWindowViewModelErrorTests: XCTestCase {
    private var temporaryRoot: URL!
    private var audioURL: URL!
    private var defaultsSuiteName: String!
    private var isolatedDefaults: UserDefaults!
    private var settings: AppSettings!
    private var viewModel: MainWindowViewModel!

    override func setUpWithError() throws {
        temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        audioURL = temporaryRoot.appendingPathComponent("retry.wav")
        XCTAssertTrue(FileManager.default.createFile(atPath: audioURL.path, contents: Data(count: 64)))
        defaultsSuiteName = "MainWindowViewModelErrorTests.\(UUID().uuidString)"
        isolatedDefaults = UserDefaults(suiteName: defaultsSuiteName)
        settings = AppSettings(defaults: isolatedDefaults)
    }

    override func tearDownWithError() throws {
        viewModel?.cancelCurrentOperation()
        if let defaultsSuiteName {
            isolatedDefaults?.removePersistentDomain(forName: defaultsSuiteName)
        }
        try? FileManager.default.removeItem(at: temporaryRoot)
    }

    private func makeViewModel(
        transcriber: any Transcriber = WhisperKitTranscriber(),
        modelDownloadService: (any ModelDownloading)? = nil
    ) -> MainWindowViewModel {
        let modelsRoot = temporaryRoot.appendingPathComponent("Models", isDirectory: true)
        let availability = ModelAvailabilityService(modelsRoot: modelsRoot)
        return makeTestMainWindowViewModel(
            transcriber: transcriber,
            audioImportService: AudioImportService(
                importsRoot: temporaryRoot.appendingPathComponent("Imports", isDirectory: true)),
            fileAccess: SecurityScopedFileAccess(),
            settings: settings,
            modelAvailability: availability,
            modelDownloadService: modelDownloadService
                ?? ModelDownloadService(
                    modelsRoot: modelsRoot,
                    modelAvailability: availability,
                    sleepClock: ContinuousSleepClock()
                ),
            historyStore: HistoryStore(
                historyRoot: temporaryRoot.appendingPathComponent("History", isDirectory: true),
                temporaryRoot: temporaryRoot.appendingPathComponent("TempTranscripts", isDirectory: true)
            )
        )
    }

    private func configureForTranscription() {
        settings.selectedModelID = "base"
        viewModel.selectedFile = AudioFileInfo(
            url: audioURL,
            fileName: audioURL.lastPathComponent,
            fileExtension: "wav",
            fileSizeBytes: 64
        )
        viewModel.downloadedModelIDs = ["base"]
    }

    private func waitUntil(
        timeoutNanoseconds: UInt64 = 5_000_000_000,
        pollNanoseconds: UInt64 = 10_000_000,
        condition: @escaping () -> Bool
    ) async throws {
        let deadline = DispatchTime.now().uptimeNanoseconds + timeoutNanoseconds
        while DispatchTime.now().uptimeNanoseconds < deadline {
            if condition() { return }
            try await Task.sleep(nanoseconds: pollNanoseconds)
        }
        XCTFail("Condition not met within timeout")
    }

    func testHandleErrorClassifiesCriticalErrorsWithoutChangingUIStateWhenPreserved() {
        viewModel = makeViewModel()
        viewModel.restoreTranscript(Transcript(sourceFileName: "done.wav", fullText: "done"))
        XCTAssertEqual(viewModel.uiState, .done)

        viewModel.handleError(AppError.invalidConfiguration, context: .general, preserveUIState: true)

        XCTAssertEqual(viewModel.criticalErrorTitle, L("設定エラー", comment: "Configuration error title"))
        XCTAssertEqual(viewModel.criticalErrorMessage, L("アプリ設定が不正です。", comment: "Invalid configuration"))
        XCTAssertNil(viewModel.inlineErrorMessage)
        XCTAssertNil(viewModel.lastRecoverableAction)
        XCTAssertEqual(viewModel.uiState, .done)
        XCTAssertEqual(viewModel.progressDisplay, .done())

        let bookmarkViewModel = makeViewModel()
        bookmarkViewModel.restoreTranscript(Transcript(sourceFileName: "done.wav", fullText: "done"))
        bookmarkViewModel.handleError(AppError.bookmarkResolutionFailed, context: .general, preserveUIState: true)
        XCTAssertEqual(
            bookmarkViewModel.criticalErrorTitle,
            L("ファイルアクセスエラー", comment: "File access error title")
        )
        XCTAssertEqual(
            bookmarkViewModel.criticalErrorMessage,
            L("保存済みファイルへのアクセスを復元できませんでした。", comment: "Bookmark resolution failed")
        )
        XCTAssertEqual(bookmarkViewModel.uiState, .done)
    }

    func testHandleErrorMapsInlineRetryActionsByErrorContext() {
        viewModel = makeViewModel()
        let fileURL = audioURL!
        let cases: [(MainWindowViewModel.ErrorContext, MainWindowViewModel.RecoverableAction)] = [
            (
                .fileImport(url: fileURL, preferredFileName: "preferred.wav"),
                .fileImport(url: fileURL, preferredFileName: "preferred.wav")
            ),
            (.transcription, .transcription),
            (.modelDownload, .modelDownload),
            (.export(.srt), .export(format: .srt)),
        ]

        for (context, expectedAction) in cases {
            viewModel.handleError(AppError.fileAccessDenied, context: context, preserveUIState: true)

            XCTAssertTrue(viewModel.canRetryError)
            XCTAssertEqual(viewModel.lastRecoverableAction, expectedAction)
            XCTAssertNil(viewModel.criticalErrorMessage)
        }

        viewModel.handleError(AppError.modelNotDownloaded("Base"), context: .general, preserveUIState: true)
        XCTAssertEqual(viewModel.inlineErrorTitle, L("モデル未ダウンロード", comment: "Model not downloaded title"))
        XCTAssertFalse(viewModel.canRetryError)
        XCTAssertNil(viewModel.lastRecoverableAction)
    }

    func testRetryLastActionStartsTranscriptionAgain() async throws {
        let gate = AsyncGate()
        defer { gate.open() }
        viewModel = makeViewModel(transcriber: MockTranscriber(gate: gate))
        configureForTranscription()
        viewModel.lastRecoverableAction = .transcription

        viewModel.retryLastAction()

        XCTAssertNotNil(viewModel.transcriptionTask)
        XCTAssertTrue(viewModel.isBusy)
        XCTAssertNil(viewModel.lastRecoverableAction)
    }

    func testRetryLastActionStartsModelDownloadAgain() async throws {
        let gate = AsyncGate()
        defer { gate.open() }
        let service = CountingModelDownloadService(gate: gate)
        viewModel = makeViewModel(modelDownloadService: service)
        settings.selectedModelID = "base"
        viewModel.downloadedModelIDs = []
        viewModel.lastRecoverableAction = .modelDownload

        viewModel.retryLastAction()
        try await waitUntil { service.downloadCount == 1 }

        XCTAssertNil(viewModel.lastRecoverableAction)
    }

    func testRetryLastActionStartsFileImportAgain() async throws {
        viewModel = makeViewModel()
        viewModel.lastRecoverableAction = .fileImport(url: audioURL, preferredFileName: nil)

        viewModel.retryLastAction()
        try await waitUntil { self.viewModel.selectedFile != nil && !self.viewModel.isBusy }

        XCTAssertEqual(viewModel.selectedFile?.url.lastPathComponent, audioURL.lastPathComponent)
        XCTAssertNil(viewModel.inlineErrorMessage)
        XCTAssertNil(viewModel.lastRecoverableAction)
    }
}

private final class CountingModelDownloadService: ModelDownloading, @unchecked Sendable {
    private let lock = NSLock()
    private let gate: AsyncGate?
    private var count = 0

    init(gate: AsyncGate? = nil) {
        self.gate = gate
    }

    var downloadCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }

    func downloadIfNeeded(
        whisperKitModelName _: String,
        modelDisplayName _: String?,
        progressHandler _: (@Sendable (TranscriptionProgressUpdate) -> Void)?
    ) async throws -> URL {
        lock.lock()
        count += 1
        lock.unlock()
        await gate?.wait()
        throw URLError(.timedOut)
    }

    func deleteModel(whisperKitModelName _: String) throws {}
}
