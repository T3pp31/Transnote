import XCTest

@testable import LocalTranscriber

extension MainWindowViewModelProgressTests {
    func testModelDownloadButtonIsShownForModelThatIsNotDownloaded() {
        isolatedSettings.selectedModelID = "base"
        viewModel = makeIsolatedViewModel()
        viewModel.downloadedModelIDs = []

        XCTAssertTrue(viewModel.shouldShowModelDownloadButton)
        XCTAssertTrue(viewModel.canDownloadSelectedModel)
    }

    func testModelDownloadButtonIsHiddenForDownloadedModel() {
        isolatedSettings.selectedModelID = "base"
        viewModel = makeIsolatedViewModel()
        viewModel.downloadedModelIDs = ["base"]

        XCTAssertFalse(viewModel.shouldShowModelDownloadButton)
        XCTAssertFalse(viewModel.canDownloadSelectedModel)
    }

    func testModelDownloadButtonRemainsShownButCannotRunWhileDownloading() {
        isolatedSettings.selectedModelID = "base"
        viewModel = makeIsolatedViewModel()
        viewModel.downloadedModelIDs = []
        viewModel.simulateModelDownloadForTesting()

        XCTAssertTrue(viewModel.shouldShowModelDownloadButton)
        XCTAssertFalse(viewModel.canDownloadSelectedModel)
    }

    func testStartTranscriptionIsRejectedWhileModelDownloadIsSimulated() {
        isolatedSettings.selectedModelID = "base"
        viewModel = makeIsolatedViewModel()
        viewModel.downloadedModelIDs = ["base"]
        viewModel.selectedFile = AudioFileInfo(
            url: audioURL,
            fileName: audioURL.lastPathComponent,
            fileExtension: "wav",
            fileSizeBytes: 64
        )
        viewModel.simulateModelDownloadForTesting()

        viewModel.startTranscription()

        XCTAssertEqual(viewModel.uiState, .preparing)
        XCTAssertEqual(viewModel.progressDisplay.phase, .downloadingModel)
        XCTAssertTrue(viewModel.isDownloadingModel)
        XCTAssertTrue(viewModel.isBusy)
        XCTAssertTrue(viewModel.canCancel)
        XCTAssertNil(viewModel.transcriptionTask)
        XCTAssertEqual(viewModel.inlineErrorTitle, L("処理中", comment: "Busy title"))
        XCTAssertEqual(
            viewModel.inlineErrorMessage,
            L("別の処理を実行中のため開始できません。", comment: "Busy message")
        )
        XCTAssertFalse(viewModel.canRetryError)
        XCTAssertEqual(
            viewModel.cancelActionAccessibilityLabel,
            L("ダウンロードをキャンセル", comment: "Cancel model download accessibility label")
        )
        XCTAssertEqual(
            viewModel.cancelActionHelp,
            L("ダウンロードをキャンセル（⌘.）", comment: "Cancel model download shortcut help")
        )
        XCTAssertEqual(
            viewModel.startTranscriptionDisabledReason,
            L("文字起こし処理中です", comment: "Transcription is busy")
        )
    }

    func testCancelTranscriptionDuringModelDownloadPreservesDownloadState() {
        isolatedSettings.selectedModelID = "base"
        viewModel = makeIsolatedViewModel()
        viewModel.simulateModelDownloadForTesting()

        viewModel.cancelTranscription()

        XCTAssertEqual(viewModel.uiState, .preparing)
        XCTAssertEqual(viewModel.progressDisplay.phase, .downloadingModel)
        XCTAssertTrue(viewModel.isDownloadingModel)
        XCTAssertTrue(viewModel.isBusy)
    }

    func testCancelModelDownloadDuringTranscriptionPreservesTranscriptionState() async throws {
        let gate = ProgressGate()
        let mock = MockProgressTranscriber(
            partialTexts: ["partial"],
            finalText: "final",
            delayNanoseconds: 0,
            progressGates: [gate]
        )
        viewModel = makeIsolatedViewModel(transcriber: mock)
        configureForTranscription()
        defer {
            gate.open()
            viewModel.cancelTranscription()
        }
        viewModel.startTranscription()
        try await waitUntil { self.viewModel.uiState == .transcribing }

        viewModel.cancelModelDownload()

        XCTAssertEqual(viewModel.uiState, .transcribing)
        XCTAssertEqual(viewModel.progressDisplay.phase, .transcribing)
        XCTAssertEqual(viewModel.transcriptText, "partial")
        XCTAssertTrue(viewModel.isBusy)
        XCTAssertFalse(viewModel.isDownloadingModel)
    }

    func testModelDownloadGuidanceIsShownForModelThatIsNotDownloaded() {
        isolatedSettings.selectedModelID = "base"
        viewModel = makeIsolatedViewModel()
        viewModel.downloadedModelIDs = []

        XCTAssertEqual(
            viewModel.modelDownloadGuidance,
            L("初回はモデルのダウンロードが必要です（音声は端末内で処理し、通信はダウンロード時のみ）")
        )
    }

    func testModelDownloadGuidanceIsHiddenForDownloadedModel() {
        isolatedSettings.selectedModelID = "base"
        viewModel = makeIsolatedViewModel()
        viewModel.downloadedModelIDs = ["base"]

        XCTAssertNil(viewModel.modelDownloadGuidance)
    }

    func testCancelActionLabelsSwitchForModelDownload() {
        isolatedSettings.selectedModelID = "base"
        viewModel = makeIsolatedViewModel()
        viewModel.simulateModelDownloadForTesting()

        XCTAssertEqual(
            viewModel.cancelActionAccessibilityLabel,
            L("ダウンロードをキャンセル", comment: "Cancel model download accessibility label")
        )
        XCTAssertEqual(viewModel.cancelMenuTitle, viewModel.cancelActionAccessibilityLabel)
        XCTAssertEqual(
            viewModel.cancelActionHelp,
            L("ダウンロードをキャンセル（⌘.）", comment: "Cancel model download shortcut help")
        )
    }

    func testCancelActionLabelsStayOnTranscriptionDuringTranscription() {
        isolatedSettings.selectedModelID = "base"
        viewModel = makeIsolatedViewModel()
        viewModel.uiState = .transcribing

        XCTAssertEqual(
            viewModel.cancelActionAccessibilityLabel,
            L("文字起こしをキャンセル", comment: "Cancel transcription accessibility label")
        )
        XCTAssertEqual(viewModel.cancelMenuTitle, viewModel.cancelActionAccessibilityLabel)
        XCTAssertEqual(
            viewModel.cancelActionHelp,
            L("文字起こしをキャンセル（⌘.）", comment: "Cancel transcription shortcut help")
        )
    }

    func testRecoverableModelNotDownloadedErrorUsesInlineBannerOnly() {
        isolatedSettings.selectedModelID = "base"
        viewModel = makeIsolatedViewModel()
        viewModel.selectedFile = AudioFileInfo(
            url: audioURL,
            fileName: audioURL.lastPathComponent,
            fileExtension: "wav",
            fileSizeBytes: 64
        )
        viewModel.downloadedModelIDs = []

        viewModel.startTranscription()

        XCTAssertEqual(
            viewModel.inlineErrorTitle,
            L("モデル未ダウンロード", comment: "Model not downloaded title")
        )
        XCTAssertNotNil(viewModel.inlineErrorMessage)
        XCTAssertNil(viewModel.criticalErrorMessage)
        XCTAssertEqual(viewModel.uiState, .idle)
    }

    func testStartTranscriptionDisabledReasonTracksBlockingCondition() {
        isolatedSettings.selectedModelID = "base"
        viewModel = makeIsolatedViewModel()
        viewModel.downloadedModelIDs = ["base"]

        // No file selected: reason points at the missing file
        XCTAssertEqual(
            viewModel.startTranscriptionDisabledReason,
            L("音声ファイルを選択してください", comment: "Select an audio file")
        )

        // File selected: no blocking condition remains, start is available
        viewModel.selectedFile = AudioFileInfo(
            url: audioURL,
            fileName: audioURL.lastPathComponent,
            fileExtension: "wav",
            fileSizeBytes: 64
        )
        XCTAssertNil(viewModel.startTranscriptionDisabledReason)
        XCTAssertTrue(viewModel.canStartTranscription)
    }

    func testModelDownloadSuccessToastMessageWhenFileIsSelected() {
        isolatedSettings.selectedModelID = "base"
        viewModel = makeIsolatedViewModel()
        viewModel.selectedFile = AudioFileInfo(
            url: audioURL,
            fileName: audioURL.lastPathComponent,
            fileExtension: "wav",
            fileSizeBytes: 64
        )

        XCTAssertEqual(
            viewModel.modelDownloadSuccessToastMessage(),
            L("モデルのダウンロードが完了しました。文字起こしを開始できます。")
        )
    }

    func testModelDownloadSuccessToastMessageWhenNoFileIsSelected() {
        isolatedSettings.selectedModelID = "base"
        viewModel = makeIsolatedViewModel()

        XCTAssertEqual(
            viewModel.modelDownloadSuccessToastMessage(),
            L("モデルのダウンロードが完了しました。音声ファイルを選択してください。")
        )
    }

    func testCancelActiveOperationCancelsModelDownloadAndAllowsRestart() async throws {
        let modelsRoot = isolatedRoot.appendingPathComponent("DownloadCancelModels", isDirectory: true)
        try FileManager.default.createDirectory(at: modelsRoot, withIntermediateDirectories: true)
        let availability = ModelAvailabilityService(modelsRoot: modelsRoot)
        let downloadStarted = ProgressGate()
        let downloadCancelled = ProgressGate()
        let attemptCount = DownloadAttemptBox()

        let downloadService = ModelDownloadService(
            modelsRoot: modelsRoot,
            modelAvailability: availability,
            downloadModel: { variant, downloadBase, _ in
                let currentAttempt = attemptCount.increment()
                if currentAttempt == 1 {
                    downloadStarted.open()
                    try await withTaskCancellationHandler {
                        try await Task.sleep(nanoseconds: 10_000_000_000)
                    } onCancel: {
                        downloadCancelled.open()
                    }
                }
                let folder = downloadBase.appendingPathComponent("openai_whisper-\(variant)", isDirectory: true)
                try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                for name in ["MelSpectrogram", "AudioEncoder", "TextDecoder"] {
                    try Data("model".utf8).write(to: folder.appendingPathComponent("\(name).mlmodelc"))
                }
                return folder
            },
            verifyModelIntegrity: { _, _ in },
            retryDelayNanoseconds: { _ in 0 },
            sleepClock: ContinuousSleepClock()
        )

        isolatedSettings.selectedModelID = "base"
        viewModel = makeIsolatedViewModel(
            modelsRoot: modelsRoot,
            modelAvailability: availability,
            modelDownloadService: downloadService
        )
        XCTAssertTrue(viewModel.canDownloadSelectedModel)

        viewModel.downloadSelectedModel()
        await downloadStarted.wait()
        XCTAssertTrue(viewModel.isDownloadingModel)
        XCTAssertTrue(viewModel.canCancel)

        // UI から呼ばれる cancelCurrentOperation がモデルダウンロードの Task を実際にキャンセルする
        viewModel.cancelCurrentOperation()
        await downloadCancelled.wait()
        XCTAssertEqual(viewModel.uiState, .idle)
        XCTAssertFalse(viewModel.isBusy)
        XCTAssertNil(viewModel.errorMessage)

        // キャンセル後に再度ダウンロードを開始して正常完了できること
        viewModel.downloadSelectedModel()
        try await waitUntil { self.viewModel.downloadedModelIDs.contains("base") && !self.viewModel.isBusy }
        XCTAssertEqual(attemptCount.value, 2)
    }

    func testModelDownloadCancelFailureAndCompletionPreserveDoneStateWithExistingTranscript() async throws {
        let modelsRoot = isolatedRoot.appendingPathComponent("DownloadDoneStateModels", isDirectory: true)
        try FileManager.default.createDirectory(at: modelsRoot, withIntermediateDirectories: true)
        let availability = ModelAvailabilityService(modelsRoot: modelsRoot)
        let cancelStarted = ProgressGate()
        let cancelObserved = ProgressGate()
        let attemptCount = DownloadAttemptBox()

        let downloadService = ModelDownloadService(
            modelsRoot: modelsRoot,
            modelAvailability: availability,
            downloadModel: { variant, downloadBase, _ in
                let currentAttempt = attemptCount.increment()
                switch currentAttempt {
                case 1:
                    cancelStarted.open()
                    try await withTaskCancellationHandler {
                        try await Task.sleep(nanoseconds: 10_000_000_000)
                    } onCancel: {
                        cancelObserved.open()
                    }
                    throw CancellationError()
                case 2:
                    throw AppError.fileAccessDenied
                default:
                    let folder = downloadBase.appendingPathComponent("openai_whisper-\(variant)", isDirectory: true)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    for name in ["MelSpectrogram", "AudioEncoder", "TextDecoder"] {
                        try Data("model".utf8).write(to: folder.appendingPathComponent("\(name).mlmodelc"))
                    }
                    return folder
                }
            },
            verifyModelIntegrity: { _, _ in },
            retryDelayNanoseconds: { _ in 0 },
            sleepClock: ContinuousSleepClock()
        )

        isolatedSettings.selectedModelID = "base"
        viewModel = makeIsolatedViewModel(
            modelsRoot: modelsRoot,
            modelAvailability: availability,
            modelDownloadService: downloadService
        )
        let existing = Transcript(sourceFileName: "done.wav", fullText: "完了済みテキスト")
        viewModel.restoreTranscript(existing)
        XCTAssertEqual(viewModel.uiState, .done)
        XCTAssertEqual(viewModel.progressDisplay, .done())

        // 1) ダウンロードキャンセル時に .done / .done() が復元されること
        viewModel.downloadSelectedModel()
        await cancelStarted.wait()
        XCTAssertTrue(viewModel.isDownloadingModel)
        viewModel.cancelModelDownload()
        await cancelObserved.wait()
        XCTAssertEqual(viewModel.uiState, .done)
        XCTAssertEqual(viewModel.progressDisplay, .done())
        XCTAssertEqual(viewModel.currentTranscript?.id, existing.id)

        // 2) ダウンロード失敗時にも .done / .done() が維持されること
        viewModel.downloadSelectedModel()
        try await waitUntil { !self.viewModel.isBusy && self.viewModel.inlineErrorMessage != nil }
        XCTAssertEqual(viewModel.uiState, .done)
        XCTAssertEqual(viewModel.progressDisplay, .done())
        XCTAssertEqual(viewModel.currentTranscript?.id, existing.id)

        // 3) ダウンロード完了時にも .done / .done() が維持されること
        viewModel.downloadSelectedModel()
        try await waitUntil { self.viewModel.downloadedModelIDs.contains("base") && !self.viewModel.isBusy }
        XCTAssertEqual(viewModel.uiState, .done)
        XCTAssertEqual(viewModel.progressDisplay, .done())
        XCTAssertEqual(viewModel.currentTranscript?.id, existing.id)
    }

    func testDeleteSelectedModelRunsOffMainActorAndBlocksOtherOperations() async throws {
        let service = BlockingModelDownloadService()
        isolatedSettings.selectedModelID = "base"
        viewModel = makeIsolatedViewModel(modelDownloadService: service)
        viewModel.downloadedModelIDs = ["base"]
        defer { service.finishDelete() }

        viewModel.deleteSelectedModel()

        XCTAssertTrue(viewModel.isDeletingModel)
        XCTAssertTrue(viewModel.isBusy)
        XCTAssertFalse(viewModel.canCancel)
        try await waitUntil { service.deleteStarted }
        XCTAssertTrue(viewModel.isBusy)

        service.finishDelete()
        try await waitUntil { !self.viewModel.isBusy }

        XCTAssertFalse(service.deleteRanOnMainThread)
        XCTAssertEqual(service.deletedModelNames, ["base"])
        XCTAssertFalse(viewModel.downloadedModelIDs.contains("base"))
    }

    func testDeleteSelectedModelFailurePreservesCompletedUIStateAndProgressDisplay() async throws {
        isolatedSettings.selectedModelID = "base"
        viewModel = makeIsolatedViewModel(modelDownloadService: FailingDeleteModelDownloadService())
        viewModel.downloadedModelIDs = ["base"]
        let existing = Transcript(sourceFileName: "done.wav", fullText: "完了済みテキスト")
        viewModel.restoreTranscript(existing)
        XCTAssertEqual(viewModel.uiState, .done)
        XCTAssertEqual(viewModel.progressDisplay, .done())

        viewModel.deleteSelectedModel()
        try await waitUntil { !self.viewModel.isBusy && self.viewModel.inlineErrorMessage != nil }

        XCTAssertEqual(viewModel.uiState, .done)
        XCTAssertEqual(viewModel.progressDisplay, .done())
        XCTAssertEqual(viewModel.currentTranscript?.id, existing.id)
        XCTAssertNotNil(viewModel.inlineErrorMessage)
        XCTAssertFalse(viewModel.canRetryError)
        XCTAssertFalse(viewModel.isDeletingModel)
    }
}

private final class FailingDeleteModelDownloadService: ModelDownloading, @unchecked Sendable {
    func downloadIfNeeded(
        whisperKitModelName _: String,
        modelDisplayName _: String?,
        progressHandler _: (@Sendable (TranscriptionProgressUpdate) -> Void)?
    ) async throws -> URL {
        throw AppError.transcriptionFailed("download is not used by this test")
    }

    func deleteModel(whisperKitModelName _: String) throws {
        throw AppError.fileAccessDenied
    }
}

private final class BlockingModelDownloadService: ModelDownloading, @unchecked Sendable {
    private let condition = NSCondition()
    private var started = false
    private var canFinish = false
    private var ranOnMainThread = false
    private var deletedNames: [String] = []

    var deleteStarted: Bool {
        condition.lock()
        defer { condition.unlock() }
        return started
    }

    var deleteRanOnMainThread: Bool {
        condition.lock()
        defer { condition.unlock() }
        return ranOnMainThread
    }

    var deletedModelNames: [String] {
        condition.lock()
        defer { condition.unlock() }
        return deletedNames
    }

    func downloadIfNeeded(
        whisperKitModelName _: String,
        modelDisplayName _: String?,
        progressHandler _: (@Sendable (TranscriptionProgressUpdate) -> Void)?
    ) async throws -> URL {
        throw AppError.transcriptionFailed("download is not used by this test")
    }

    func deleteModel(whisperKitModelName: String) throws {
        condition.lock()
        ranOnMainThread = Thread.isMainThread
        deletedNames.append(whisperKitModelName)
        started = true
        condition.broadcast()
        while !canFinish {
            condition.wait()
        }
        condition.unlock()
    }

    func finishDelete() {
        condition.lock()
        canFinish = true
        condition.broadcast()
        condition.unlock()
    }
}
