import XCTest

@testable import LocalTranscriber

extension MainWindowViewModelImportTests {
    func testSelectFileImportsExtensionlessM4APlaceholderName() async throws {
        let sourceURL = sourceRoot.appendingPathComponent("CFNetworkDownload_tmp")
        let m4aHeader = Data([
            0x00, 0x00, 0x00, 0x1c, 0x66, 0x74, 0x79, 0x70,
            0x4d, 0x34, 0x41, 0x20, 0x00, 0x00, 0x00, 0x00,
            0x6d, 0x70, 0x34, 0x32, 0x69, 0x73, 0x6f, 0x6d,
        ])
        FileManager.default.createFile(atPath: sourceURL.path, contents: m4aHeader)

        viewModel.selectFile(url: sourceURL)
        await viewModel.importTask?.value

        XCTAssertNil(viewModel.errorMessage)
        XCTAssertEqual(viewModel.selectedFile?.fileExtension, "m4a")
        XCTAssertTrue(viewModel.selectedFile?.fileName.hasSuffix(".m4a") == true)
        XCTAssertTrue(
            viewModel.selectedFile?.url.path.hasPrefix(importsRoot.path) == true
        )
    }

    func testSelectFileRejectsUnresolvablePlaceholderNameAndPreservesPreviousResult() async throws {
        let existingURL = sourceRoot.appendingPathComponent("previous.wav")
        XCTAssertTrue(FileManager.default.createFile(atPath: existingURL.path, contents: Data("prev".utf8)))
        viewModel.selectFile(url: existingURL)
        await viewModel.importTask?.value
        let previousSelected = try XCTUnwrap(viewModel.selectedFile)

        let sourceURL = sourceRoot.appendingPathComponent("file URL")
        XCTAssertTrue(FileManager.default.createFile(atPath: sourceURL.path, contents: Data("fake audio".utf8)))

        viewModel.selectFile(url: sourceURL)
        await viewModel.importTask?.value

        XCTAssertEqual(viewModel.errorMessage, AppError.unsupportedFileExtension("unknown").errorDescription)
        XCTAssertEqual(viewModel.selectedFile, previousSelected)
    }

    func testSelectFileRemovesPreviousSandboxCopyInInjectedImportsRoot() async throws {
        let firstSource = sourceRoot.appendingPathComponent("first.wav")
        let secondSource = sourceRoot.appendingPathComponent("second.wav")
        XCTAssertTrue(FileManager.default.createFile(atPath: firstSource.path, contents: Data("first".utf8)))
        XCTAssertTrue(FileManager.default.createFile(atPath: secondSource.path, contents: Data("second".utf8)))

        viewModel.selectFile(url: firstSource)
        await viewModel.importTask?.value
        let firstImported = try XCTUnwrap(viewModel.selectedFile?.url)
        XCTAssertTrue(FileManager.default.fileExists(atPath: firstImported.path))

        viewModel.selectFile(url: secondSource)
        await viewModel.importTask?.value
        let secondImported = try XCTUnwrap(viewModel.selectedFile?.url)
        XCTAssertFalse(FileManager.default.fileExists(atPath: firstImported.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: secondImported.path))
    }

    func testReselectingSameImportedFileDoesNotDeleteIt() async throws {
        let sourceURL = sourceRoot.appendingPathComponent("same.wav")
        let content = Data("same audio".utf8)
        XCTAssertTrue(FileManager.default.createFile(atPath: sourceURL.path, contents: content))

        viewModel.selectFile(url: sourceURL)
        await viewModel.importTask?.value
        let importedURL = try XCTUnwrap(viewModel.selectedFile?.url)
        XCTAssertTrue(importedURL.path.hasPrefix(importsRoot.path))

        viewModel.selectFile(url: importedURL)
        await viewModel.importTask?.value

        XCTAssertEqual(viewModel.selectedFile?.url.standardizedFileURL, importedURL.standardizedFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: importedURL.path))
        XCTAssertEqual(try Data(contentsOf: importedURL), content)
        XCTAssertNil(viewModel.errorMessage)
    }

    func testReselectingCaseOnlyRenamedImportedFileDoesNotDeleteIt() async throws {
        let sourceURL = sourceRoot.appendingPathComponent("same.wav")
        let content = Data("same audio".utf8)
        XCTAssertTrue(FileManager.default.createFile(atPath: sourceURL.path, contents: content))

        viewModel.selectFile(url: sourceURL)
        await viewModel.importTask?.value
        let importedURL = try XCTUnwrap(viewModel.selectedFile?.url)
        let renamedURL = importedURL.deletingLastPathComponent().appendingPathComponent("Same.wav")
        try FileManager.default.moveItem(at: importedURL, to: renamedURL)

        viewModel.selectFile(url: renamedURL)
        await viewModel.importTask?.value

        XCTAssertEqual(viewModel.selectedFile?.url.standardizedFileURL, renamedURL.standardizedFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: renamedURL.path))
        XCTAssertEqual(try Data(contentsOf: renamedURL), content)
        XCTAssertNil(viewModel.errorMessage)
    }

    func testReselectingImportedFileThroughSymlinkedParentDoesNotDeleteTarget() async throws {
        let sourceURL = sourceRoot.appendingPathComponent("same.wav")
        let content = Data("same audio".utf8)
        XCTAssertTrue(FileManager.default.createFile(atPath: sourceURL.path, contents: content))

        viewModel.selectFile(url: sourceURL)
        await viewModel.importTask?.value
        let importedURL = try XCTUnwrap(viewModel.selectedFile?.url)
        let linkedImportsRoot = sourceRoot.appendingPathComponent("imports-link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: linkedImportsRoot, withDestinationURL: importsRoot)
        let aliasedURL = linkedImportsRoot.appendingPathComponent(importedURL.lastPathComponent)

        viewModel.selectFile(url: aliasedURL)
        await viewModel.importTask?.value

        XCTAssertEqual(viewModel.selectedFile?.url.standardizedFileURL, aliasedURL.standardizedFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: importedURL.path))
        XCTAssertEqual(try Data(contentsOf: aliasedURL), content)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: importsRoot.path), [importedURL.lastPathComponent])
        XCTAssertNil(viewModel.errorMessage)
    }

    func testSelectFileImportsPlaceholderDropNameWithDropPreferredFileName() async throws {
        let sourceURL = sourceRoot.appendingPathComponent("file URL")
        FileManager.default.createFile(atPath: sourceURL.path, contents: Data("fake audio".utf8))

        viewModel.selectFile(url: sourceURL, preferredFileName: "recording.m4a")
        await viewModel.importTask?.value

        XCTAssertNil(viewModel.errorMessage)
        XCTAssertEqual(viewModel.selectedFile?.fileExtension, "m4a")
        XCTAssertEqual(viewModel.selectedFile?.fileName, "recording.m4a")
    }

    func testSelectFileImportsPlaceholderDropNameWithM4AContent() async throws {
        let sourceURL = sourceRoot.appendingPathComponent("file URL")
        let m4aHeader = Data([
            0x00, 0x00, 0x00, 0x1c, 0x66, 0x74, 0x79, 0x70,
            0x4d, 0x34, 0x41, 0x20, 0x00, 0x00, 0x00, 0x00,
            0x6d, 0x70, 0x34, 0x32, 0x69, 0x73, 0x6f, 0x6d,
        ])
        FileManager.default.createFile(atPath: sourceURL.path, contents: m4aHeader)

        viewModel.selectFile(url: sourceURL)
        await viewModel.importTask?.value

        XCTAssertNil(viewModel.errorMessage)
        XCTAssertEqual(viewModel.selectedFile?.fileExtension, "m4a")
        XCTAssertEqual(viewModel.selectedFile?.fileName, "imported-audio.m4a")
    }

    func testSelectFileAppliesImmediatelyWhenThereIsNoExistingResult() async throws {
        let sourceURL = sourceRoot.appendingPathComponent("CFNetworkDownload_tmp")
        let m4aHeader = Data([
            0x00, 0x00, 0x00, 0x1c, 0x66, 0x74, 0x79, 0x70,
            0x4d, 0x34, 0x41, 0x20, 0x00, 0x00, 0x00, 0x00,
            0x6d, 0x70, 0x34, 0x32, 0x69, 0x73, 0x6f, 0x6d,
        ])
        FileManager.default.createFile(atPath: sourceURL.path, contents: m4aHeader)

        viewModel.selectFile(url: sourceURL)
        await viewModel.importTask?.value

        XCTAssertFalse(viewModel.confirmFileImport)
        XCTAssertNil(viewModel.pendingFileImport)
        XCTAssertNotNil(viewModel.selectedFile)
    }

    func testSelectFileAwaitsConfirmationWhenAnExistingResultIsPresent() throws {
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

        // Confirmation is pending, file not switched yet
        XCTAssertTrue(viewModel.confirmFileImport)
        XCTAssertNotNil(viewModel.pendingFileImport)
        XCTAssertEqual(viewModel.selectedFile, previousFile)
        XCTAssertEqual(viewModel.transcriptText, "existing text")
    }

    func testConfirmedTranscriptionRestartStillRequiresDownloadedModel() async throws {
        let gate = AsyncGate()
        defer { gate.open() }
        _ = try await prepareTranscriptionRestart(gate: gate)
        let transcriptID = viewModel.currentTranscript?.id

        viewModel.startTranscription()
        viewModel.downloadedModelIDs = []
        viewModel.applyPendingFileImport()

        XCTAssertFalse(viewModel.confirmFileImport)
        XCTAssertNil(viewModel.pendingFileImport)
        XCTAssertNil(viewModel.transcriptionTask)
        XCTAssertFalse(viewModel.isBusy)
        XCTAssertNotNil(viewModel.inlineErrorMessage)
        XCTAssertEqual(viewModel.currentTranscript?.id, transcriptID)
        XCTAssertEqual(viewModel.transcriptText, "existing text")

        // 開始できなかった場合にも承認状態を持ち越さない。
        viewModel.downloadedModelIDs = ["base"]
        viewModel.startTranscription()
        XCTAssertTrue(viewModel.confirmFileImport)
        XCTAssertNil(viewModel.transcriptionTask)
        viewModel.cancelPendingFileImport()
    }

    func testFileSelectionIsIgnoredWhileTranscriptionIsRunning() async throws {
        let gate = AsyncGate()
        let transcriber = MockTranscriber(gate: gate)
        let vm = makeTestMainWindowViewModel(
            transcriber: transcriber,
            audioImportService: AudioImportService(importsRoot: importsRoot),
            fileAccess: SecurityScopedFileAccess(),
            settings: settings
        )

        settings.selectedModelID = "base"
        vm.downloadedModelIDs = ["base"]
        let sourceURL = sourceRoot.appendingPathComponent("race.wav")
        FileManager.default.createFile(atPath: sourceURL.path, contents: Data("audio".utf8))
        vm.selectFile(url: sourceURL)
        await vm.importTask?.value

        vm.startTranscription()
        XCTAssertTrue(vm.isBusy)

        let before = vm.selectedFile?.url
        let replacement = sourceRoot.appendingPathComponent("other.wav")
        FileManager.default.createFile(atPath: replacement.path, contents: Data("x".utf8))
        vm.selectFile(url: replacement)
        await vm.importTask?.value

        XCTAssertEqual(vm.selectedFile?.url, before)
        gate.open()

        try await waitUntil { !vm.isBusy }
        XCTAssertEqual(vm.currentTranscript?.fullText, "done")
        XCTAssertEqual(vm.transcriptText, "done")
    }

    func testSelectFileRunsImportOffMainThreadAndSupportsCancellation() async throws {
        let started = expectation(description: "Background file import started")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }

        let blockingManager = BlockingImportFileManager(
            onCreateTemporaryFile: { isMainThread in
                XCTAssertFalse(isMainThread, "ファイルコピーは MainActor 外で実行すること")
                started.fulfill()
                _ = release.wait(timeout: .now() + 5)
            }
        )
        let vm = makeTestMainWindowViewModel(
            audioImportService: AudioImportService(importsRoot: importsRoot, fileManager: blockingManager),
            fileAccess: SecurityScopedFileAccess(),
            settings: settings
        )

        let sourceURL = sourceRoot.appendingPathComponent("large.wav")
        try Data(repeating: 0x41, count: 128 * 1024).write(to: sourceURL)

        vm.selectFile(url: sourceURL)
        await fulfillment(of: [started], timeout: 5)

        // バックグラウンド取り込み中は操作が無効化され、キャンセル可能であること。
        XCTAssertTrue(vm.isImportingFile)
        XCTAssertTrue(vm.isBusy)
        XCTAssertTrue(vm.canCancel)
        XCTAssertNil(vm.selectedFile)
        XCTAssertEqual(
            vm.cancelActionAccessibilityLabel,
            L("取り込みをキャンセル", comment: "Cancel file import accessibility label")
        )
        XCTAssertEqual(vm.cancelMenuTitle, vm.cancelActionAccessibilityLabel)
        XCTAssertEqual(
            vm.cancelActionHelp,
            L("取り込みをキャンセル（⌘.）", comment: "Cancel file import shortcut help")
        )

        // 取り込み中にキャンセルすると直ちに busy 解除され、一時ファイルも残らないこと。
        let task = try XCTUnwrap(vm.importTask)
        vm.cancelCurrentOperation()
        XCTAssertFalse(vm.isImportingFile)
        XCTAssertFalse(vm.isBusy)

        release.signal()
        await task.value

        XCTAssertNil(vm.selectedFile, "キャンセルされた取り込みで selectedFile を更新してはならない")
        XCTAssertNil(vm.errorMessage, "キャンセル時にエラー表示を出さないこと")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: importsRoot.path), [])
    }
}
