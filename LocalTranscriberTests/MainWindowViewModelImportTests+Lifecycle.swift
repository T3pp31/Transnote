import XCTest

@testable import LocalTranscriber

extension MainWindowViewModelImportTests {
    func testConfirmedTranscriptionRestartUsesSelectedFileWithoutPendingImport() async throws {
        // saveTemporary は historyRoot に関係なく固定パスへ書くため、既存データを保存・復元する。
        let recoveryURL = AppDirectories.tempTranscriptsDirectory.appendingPathComponent("recovery.json")
        let recoveryData: Data?
        if FileManager.default.fileExists(atPath: recoveryURL.path) {
            recoveryData = try Data(contentsOf: recoveryURL)
        } else {
            recoveryData = nil
        }
        defer {
            if let recoveryData {
                try? recoveryData.write(to: recoveryURL, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: recoveryURL)
            }
        }
        let gate = AsyncGate()
        defer { gate.open() }
        let selectedFile = try await prepareTranscriptionRestart(gate: gate)
        viewModel.transcriptText = "edited text"

        viewModel.startTranscription()

        XCTAssertTrue(viewModel.confirmFileImport)
        XCTAssertNil(viewModel.pendingFileImport)
        XCTAssertNil(viewModel.transcriptionTask)
        XCTAssertFalse(viewModel.isBusy)
        XCTAssertEqual(viewModel.transcriptText, "edited text")
        XCTAssertEqual(viewModel.currentTranscript?.fullText, "edited text")
        XCTAssertEqual(viewModel.baselineTranscriptText, "existing text")

        viewModel.applyPendingFileImport()

        XCTAssertFalse(viewModel.confirmFileImport)
        XCTAssertNil(viewModel.pendingFileImport)
        XCTAssertEqual(viewModel.selectedFile, selectedFile)
        XCTAssertTrue(FileManager.default.fileExists(atPath: selectedFile.url.path))
        XCTAssertTrue(viewModel.isBusy)
        XCTAssertEqual(viewModel.uiState, .preparing)
        XCTAssertNil(viewModel.currentTranscript)
        XCTAssertEqual(viewModel.transcriptText, "")
        let task = try XCTUnwrap(viewModel.transcriptionTask)

        gate.open()
        await task.value

        XCTAssertEqual(viewModel.uiState, .done)
        XCTAssertEqual(viewModel.currentTranscript?.sourceFileName, selectedFile.fileName)
        XCTAssertEqual(viewModel.transcriptText, "done")
        XCTAssertFalse(viewModel.isBusy)
        XCTAssertNil(viewModel.transcriptionTask)

        // 承認は今回の再実行にだけ有効で、次回は再び確認する。
        viewModel.startTranscription()
        XCTAssertTrue(viewModel.confirmFileImport)
        XCTAssertNil(viewModel.transcriptionTask)
        XCTAssertEqual(viewModel.transcriptText, "done")
        viewModel.cancelPendingFileImport()
    }

    func testFailedFileImportPreservesCompletedUIStateAndProgressDisplay() async throws {
        let existingTranscript = Transcript(
            sourceFileName: "completed.wav",
            fullText: "完了済みテキスト"
        )
        viewModel.restoreTranscript(existingTranscript)
        XCTAssertEqual(viewModel.uiState, .done)
        XCTAssertEqual(viewModel.progressDisplay, .done())

        let missingURL = sourceRoot.appendingPathComponent("missing.wav")
        viewModel.selectFile(url: missingURL)
        XCTAssertTrue(viewModel.confirmFileImport)

        viewModel.applyPendingFileImport()
        await viewModel.importTask?.value

        XCTAssertEqual(viewModel.uiState, .done, "ファイル取り込み失敗時に既存の完了状態を待機中へ戻さないこと")
        XCTAssertEqual(viewModel.progressDisplay, .done())
        XCTAssertEqual(viewModel.currentTranscript?.id, existingTranscript.id)
        XCTAssertEqual(viewModel.transcriptText, "完了済みテキスト")
        XCTAssertNotNil(viewModel.inlineErrorMessage)
        XCTAssertTrue(viewModel.canRetryError)
        XCTAssertFalse(viewModel.isBusy)
    }

    func testHandleImportsClearedClearsSelectionUnderImportsDirectory() throws {
        let copiedURL = importsRoot.appendingPathComponent("cleared-\(UUID().uuidString).wav")
        defer { try? FileManager.default.removeItem(at: copiedURL) }
        try Data("audio".utf8).write(to: copiedURL)

        viewModel.selectedFile = AudioFileInfo(
            url: copiedURL,
            fileName: copiedURL.lastPathComponent,
            fileExtension: "wav",
            fileSizeBytes: 5
        )
        settings.selectedModelID = "base"
        viewModel.downloadedModelIDs = ["base"]
        XCTAssertTrue(viewModel.canStartTranscription)

        viewModel.playingSegmentID = UUID()
        viewModel.isSegmentPaused = true
        try FileManager.default.removeItem(at: copiedURL)
        viewModel.handleImportsCleared()

        XCTAssertNil(viewModel.selectedFile)
        XCTAssertNil(viewModel.playingSegmentID)
        XCTAssertFalse(viewModel.isSegmentPaused)
        XCTAssertFalse(viewModel.canStartTranscription)
        XCTAssertEqual(
            viewModel.startTranscriptionDisabledReason,
            L("音声ファイルを選択してください", comment: "Select an audio file")
        )
    }

    func testCannotStartTranscriptionWhenSelectedFileWasDeleted() throws {
        let externalURL = sourceRoot.appendingPathComponent("deleted.wav")
        try Data("audio".utf8).write(to: externalURL)
        viewModel.selectedFile = AudioFileInfo(
            url: externalURL,
            fileName: externalURL.lastPathComponent,
            fileExtension: "wav",
            fileSizeBytes: 5
        )
        settings.selectedModelID = "base"
        viewModel.downloadedModelIDs = ["base"]
        XCTAssertTrue(viewModel.canStartTranscription)

        try FileManager.default.removeItem(at: externalURL)
        viewModel.refreshSelectedFileAvailability()

        XCTAssertNotNil(viewModel.selectedFile)
        XCTAssertFalse(viewModel.canStartTranscription)
        XCTAssertEqual(
            viewModel.startTranscriptionDisabledReason,
            L("音声ファイルを選択してください", comment: "Select an audio file")
        )
    }

    func testRepeatedCanStartAndDisabledReasonReadsDoNotRepeatFileExistsChecks() throws {
        var checkCount = 0
        var existsOnDisk = true
        let vm = makeTestMainWindowViewModel(
            audioImportService: AudioImportService(importsRoot: importsRoot),
            fileAccess: SecurityScopedFileAccess(),
            settings: settings,
            fileExistsChecker: { _ in
                checkCount += 1
                return existsOnDisk
            }
        )
        settings.selectedModelID = "base"
        vm.downloadedModelIDs = ["base"]

        let externalURL = sourceRoot.appendingPathComponent("cached.wav")
        vm.selectedFile = AudioFileInfo(
            url: externalURL,
            fileName: "cached.wav",
            fileExtension: "wav",
            fileSizeBytes: 5
        )
        XCTAssertEqual(checkCount, 1, "ファイル選択時に 1 回だけ存在確認すること")

        for _ in 0..<10 {
            XCTAssertTrue(vm.canStartTranscription)
            XCTAssertNil(vm.startTranscriptionDisabledReason)
            XCTAssertEqual(vm.existingSelectedFile?.url, externalURL)
        }
        XCTAssertEqual(checkCount, 1, "UI 再評価相当の連続参照で fileExists を再実行しないこと")

        existsOnDisk = false
        vm.refreshSelectedFileAvailability()
        XCTAssertEqual(checkCount, 2)
        XCTAssertFalse(vm.canStartTranscription)
        XCTAssertNil(vm.existingSelectedFile)
    }

    func testHandleImportsClearedKeepsSelectionOutsideImportsDirectory() throws {
        let externalURL = sourceRoot.appendingPathComponent("external.wav")
        try Data("audio".utf8).write(to: externalURL)
        viewModel.selectedFile = AudioFileInfo(
            url: externalURL,
            fileName: externalURL.lastPathComponent,
            fileExtension: "wav",
            fileSizeBytes: 5
        )

        viewModel.handleImportsCleared()

        XCTAssertEqual(viewModel.selectedFile?.url, externalURL)
    }
}
