import XCTest

@testable import LocalTranscriber

extension MainWindowViewModelImportTests {
    func testApplyPendingFileImportReplacesResultAfterConfirmation() async throws {
        seedExistingTranscriptResult()
        let sourceURL = sourceRoot.appendingPathComponent("CFNetworkDownload_tmp")
        let m4aHeader = Data([
            0x00, 0x00, 0x00, 0x1c, 0x66, 0x74, 0x79, 0x70,
            0x4d, 0x34, 0x41, 0x20, 0x00, 0x00, 0x00, 0x00,
            0x6d, 0x70, 0x34, 0x32, 0x69, 0x73, 0x6f, 0x6d,
        ])
        FileManager.default.createFile(atPath: sourceURL.path, contents: m4aHeader)

        viewModel.selectFile(url: sourceURL)
        viewModel.applyPendingFileImport()
        await viewModel.importTask?.value

        XCTAssertFalse(viewModel.confirmFileImport)
        XCTAssertNil(viewModel.pendingFileImport)
        XCTAssertNil(viewModel.currentTranscript)
        XCTAssertEqual(viewModel.transcriptText, "")
        XCTAssertEqual(viewModel.selectedFile?.fileExtension, "m4a")
        XCTAssertNil(viewModel.transcriptionTask)
        XCTAssertFalse(viewModel.isBusy)
    }

    func testCancelPendingFileImportKeepsExistingResult() throws {
        seedExistingTranscriptResult()
        let sourceURL = sourceRoot.appendingPathComponent("CFNetworkDownload_tmp")
        let m4aHeader = Data([
            0x00, 0x00, 0x00, 0x1c, 0x66, 0x74, 0x79, 0x70,
            0x4d, 0x34, 0x41, 0x20, 0x00, 0x00, 0x00, 0x00,
            0x6d, 0x70, 0x34, 0x32, 0x69, 0x73, 0x6f, 0x6d,
        ])
        FileManager.default.createFile(atPath: sourceURL.path, contents: m4aHeader)

        let previousFile = viewModel.selectedFile

        viewModel.selectFile(url: sourceURL)
        viewModel.cancelPendingFileImport()

        XCTAssertFalse(viewModel.confirmFileImport)
        XCTAssertNil(viewModel.pendingFileImport)
        XCTAssertEqual(viewModel.selectedFile, previousFile)
        XCTAssertEqual(viewModel.transcriptText, "existing text")
    }

    func testCancelPendingFileImportRemovesDropCreatedCopy() throws {
        seedExistingTranscriptResult()
        let droppedCopy = importsRoot.appendingPathComponent("dropped.wav")
        try Data("audio".utf8).write(to: droppedCopy)
        let previousFile = viewModel.selectedFile

        viewModel.selectFile(url: droppedCopy, cleanupOnCancelURL: droppedCopy)
        viewModel.cancelPendingFileImport()

        XCTAssertFalse(viewModel.confirmFileImport)
        XCTAssertNil(viewModel.pendingFileImport)
        XCTAssertEqual(viewModel.selectedFile, previousFile)
        XCTAssertFalse(
            FileManager.default.fileExists(atPath: droppedCopy.path),
            "確認をキャンセルしたドロップコピーは削除すること"
        )
    }

    func testCancelPendingFileImportKeepsPreexistingImportsFileWithoutCopyOwnership() throws {
        seedExistingTranscriptResult()
        let existingImport = importsRoot.appendingPathComponent("existing.wav")
        try Data("audio".utf8).write(to: existingImport)

        viewModel.selectFile(url: existingImport)
        viewModel.cancelPendingFileImport()

        XCTAssertTrue(
            FileManager.default.fileExists(atPath: existingImport.path),
            "ドロップで新規作成されたコピーではない既存 Imports ファイルは削除しないこと"
        )
    }

    func testCancelPendingFileImportDoesNotDeleteOriginalFileOutsideSandbox() throws {
        seedExistingTranscriptResult()
        let original = sourceRoot.appendingPathComponent("original.wav")
        try Data("audio".utf8).write(to: original)

        viewModel.selectFile(url: original, cleanupOnCancelURL: original)
        viewModel.cancelPendingFileImport()

        XCTAssertTrue(
            FileManager.default.fileExists(atPath: original.path),
            "Imports 外にあるユーザー本来のファイルは削除しないこと"
        )
    }

    func testCancelPendingFileImportDoesNotDeleteDifferentImportsFile() throws {
        seedExistingTranscriptResult()
        let droppedCopy = importsRoot.appendingPathComponent("dropped.wav")
        let otherCopy = importsRoot.appendingPathComponent("other.wav")
        try Data("audio".utf8).write(to: droppedCopy)
        try Data("other".utf8).write(to: otherCopy)

        viewModel.selectFile(url: droppedCopy, cleanupOnCancelURL: otherCopy)
        viewModel.cancelPendingFileImport()

        XCTAssertTrue(
            FileManager.default.fileExists(atPath: droppedCopy.path),
            "pending.url と異なる cleanupOnCancelURL では対象ファイルを削除しないこと"
        )
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: otherCopy.path),
            "Imports 内でも pending.url と別ファイルなら cleanupOnCancelURL を削除しないこと"
        )
    }

    func testApplyPendingFileImportDoesNotRestartTranscriptionWhenImportFails() async throws {
        let gate = AsyncGate()
        defer { gate.open() }
        let selectedFile = try await prepareTranscriptionRestart(gate: gate)
        let transcriptID = viewModel.currentTranscript?.id
        // 未保存の編集が失われないことを検証するため、baseline と異なる内容にする。
        viewModel.transcriptText = "edited text"

        viewModel.startTranscription()
        XCTAssertTrue(viewModel.confirmFileImport)
        XCTAssertNil(viewModel.pendingFileImport)

        // インポート元が存在しないため、applyFileImport は失敗する。
        viewModel.selectFile(url: sourceRoot.appendingPathComponent("missing.wav"))
        XCTAssertNotNil(viewModel.pendingFileImport)

        viewModel.applyPendingFileImport()
        await viewModel.importTask?.value

        XCTAssertNil(viewModel.transcriptionTask, "インポート失敗後に旧ファイルの文字起こしを開始しないこと")
        XCTAssertEqual(viewModel.selectedFile, selectedFile)
        XCTAssertEqual(viewModel.currentTranscript?.id, transcriptID)
        XCTAssertEqual(viewModel.currentTranscript?.fullText, "edited text")
        XCTAssertEqual(viewModel.transcriptText, "edited text", "未保存の編集を保持すること")
        XCTAssertEqual(viewModel.baselineTranscriptText, "existing text")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: selectedFile.url.path),
            "インポート失敗時に旧ファイルの sandbox コピーを削除しないこと"
        )
        XCTAssertNotNil(viewModel.errorMessage)
        XCTAssertEqual(viewModel.uiState, .done)
        XCTAssertEqual(viewModel.progressDisplay, .done())
    }

    func testCancelledTranscriptionRestartKeepsResultAndRequiresConfirmationAgain() async throws {
        let gate = AsyncGate()
        defer { gate.open() }
        let selectedFile = try await prepareTranscriptionRestart(gate: gate)
        let transcriptID = viewModel.currentTranscript?.id
        viewModel.transcriptText = "edited text"

        viewModel.startTranscription()
        viewModel.cancelPendingFileImport()
        // キャンセル後に承認処理が呼ばれても再実行しない。
        viewModel.applyPendingFileImport()

        XCTAssertFalse(viewModel.confirmFileImport)
        XCTAssertNil(viewModel.pendingFileImport)
        XCTAssertNil(viewModel.transcriptionTask)
        XCTAssertFalse(viewModel.isBusy)
        XCTAssertEqual(viewModel.selectedFile, selectedFile)
        XCTAssertEqual(viewModel.currentTranscript?.id, transcriptID)
        XCTAssertEqual(viewModel.transcriptText, "edited text")

        viewModel.startTranscription()
        XCTAssertTrue(viewModel.confirmFileImport)
        XCTAssertNil(viewModel.transcriptionTask)
        viewModel.cancelPendingFileImport()
    }
}
