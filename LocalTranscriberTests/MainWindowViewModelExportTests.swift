import XCTest

@testable import LocalTranscriber

@MainActor
final class MainWindowViewModelExportTests: XCTestCase {
    private var tempRoot: URL!
    private var originalExportBookmark: Data?
    private let originalTranscript = Transcript(
        sourceFileName: "meeting.wav",
        fullText: "元の文字起こし",
        updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
    )
    private let editedText = "編集した文字起こし"

    override func setUpWithError() throws {
        tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: tempRoot, withIntermediateDirectories: true)
        let key = SecurityScopedFileAccess.lastExportDirectoryKey
        originalExportBookmark = UserDefaults.standard.data(forKey: key)
        UserDefaults.standard.removeObject(forKey: key)
    }

    override func tearDownWithError() throws {
        let key = SecurityScopedFileAccess.lastExportDirectoryKey
        if let originalExportBookmark {
            UserDefaults.standard.set(originalExportBookmark, forKey: key)
        } else {
            UserDefaults.standard.removeObject(forKey: key)
        }
        try? FileManager.default.removeItem(at: tempRoot)
    }

    func testCancelledExportPreservesUnsavedChanges() throws {
        let viewModel = makeViewModel(exportURL: nil)
        XCTAssertTrue(viewModel.hasUnsavedChanges)

        viewModel.exportTranscript(format: .txt)

        assertUnsavedStateUnchanged(viewModel)
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertNil(viewModel.toast)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: tempRoot.path).isEmpty)
    }

    func testFailedWritePreservesUnsavedChangesAndRetryCommitsLatestEdits() async throws {
        // 存在しない親ディレクトリで、権限や空き容量に依存せず実際の write を失敗させる。
        let destination = tempRoot.appendingPathComponent("missing/result.txt")
        let viewModel = makeViewModel(exportURL: destination)
        XCTAssertTrue(viewModel.hasUnsavedChanges)

        viewModel.exportTranscript(format: .txt)

        await waitUntil { viewModel.inlineErrorMessage != nil }
        assertUnsavedStateUnchanged(viewModel)
        XCTAssertNotNil(viewModel.inlineErrorMessage)
        XCTAssertTrue(viewModel.canRetryError)
        XCTAssertNil(viewModel.toast)
        XCTAssertFalse(FileManager.default.fileExists(atPath: destination.path))

        try FileManager.default.createDirectory(
            at: destination.deletingLastPathComponent(),
            withIntermediateDirectories: true
        )
        let latestText = "失敗後にさらに編集した文字起こし"
        viewModel.transcriptText = latestText
        viewModel.retryLastAction()

        await waitUntil { viewModel.toast != nil }
        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), latestText)
        XCTAssertEqual(viewModel.currentTranscript?.fullText, latestText)
        XCTAssertNotEqual(viewModel.currentTranscript?.updatedAt, originalTranscript.updatedAt)
        XCTAssertEqual(viewModel.baselineTranscriptText, latestText)
        XCTAssertFalse(viewModel.hasUnsavedChanges)
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertNil(viewModel.inlineErrorMessage)
        XCTAssertFalse(viewModel.canRetryError)
        XCTAssertNotNil(viewModel.toast)
    }

    func testSuccessfulExportCommitsTheWrittenTranscript() async throws {
        let destination = tempRoot.appendingPathComponent("result.json")
        let firstSegment = TranscriptSegment(startTime: 0, endTime: 1.5, text: "元の前半")
        let secondSegment = TranscriptSegment(startTime: 1.5, endTime: 3.0, text: "元の後半")
        let segmentedTranscript = Transcript(
            sourceFileName: "meeting.wav",
            fullText: "元の前半\n元の後半",
            segments: [firstSegment, secondSegment],
            updatedAt: Date(timeIntervalSince1970: 1_700_000_000)
        )
        let editedMultiLineText = "編集後の前半\n編集後の後半"
        let viewModel = makeTestMainWindowViewModel(
            fileAccess: SecurityScopedFileAccess(),
            savePanelPresenter: StubSavePanelPresenter(url: destination),
            settings: AppSettings()
        )
        viewModel.restoreTranscript(segmentedTranscript)
        viewModel.transcriptText = editedMultiLineText

        viewModel.exportTranscript(format: .json)

        await waitUntil { viewModel.toast != nil }
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let exported = try decoder.decode(Transcript.self, from: Data(contentsOf: destination))
        let committed = try XCTUnwrap(viewModel.currentTranscript)
        XCTAssertEqual(exported.id, segmentedTranscript.id)
        XCTAssertEqual(exported.fullText, editedMultiLineText)
        XCTAssertEqual(committed.fullText, exported.fullText)
        XCTAssertEqual(exported.segments.count, 2)
        XCTAssertEqual(committed.segments.count, 2)
        XCTAssertEqual(exported.segments.map(\.id), [firstSegment.id, secondSegment.id])
        XCTAssertEqual(committed.segments.map(\.id), [firstSegment.id, secondSegment.id])
        XCTAssertEqual(exported.segments.map(\.text), ["編集後の前半", "編集後の後半"])
        XCTAssertEqual(committed.segments.map(\.text), ["編集後の前半", "編集後の後半"])
        XCTAssertEqual(exported.segments.map(\.startTime), [0, 1.5])
        XCTAssertEqual(exported.segments.map(\.endTime), [1.5, 3.0])
        XCTAssertEqual(committed.segments.map(\.startTime), [0, 1.5])
        XCTAssertEqual(committed.segments.map(\.endTime), [1.5, 3.0])
        let exportedDate = try XCTUnwrap(exported.updatedAt)
        let committedDate = try XCTUnwrap(committed.updatedAt)
        XCTAssertNotEqual(committedDate, segmentedTranscript.updatedAt)
        // JSON の ISO 8601 日時は秒未満を含まない。
        XCTAssertEqual(exportedDate.timeIntervalSince1970, committedDate.timeIntervalSince1970, accuracy: 1)
        XCTAssertEqual(viewModel.baselineTranscriptText, exported.fullText)
        XCTAssertEqual(viewModel.transcriptText, editedMultiLineText)
        XCTAssertFalse(viewModel.hasUnsavedChanges)
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertNotNil(viewModel.toast)
    }

    func testFullTextEditIsReflectedInBothTXTAndSRTExports() async throws {
        let srtDestination = tempRoot.appendingPathComponent("result.srt")
        let txtDestination = tempRoot.appendingPathComponent("result.txt")
        let firstSegment = TranscriptSegment(startTime: 0, endTime: 1.5, text: "元の前半")
        let secondSegment = TranscriptSegment(startTime: 1.5, endTime: 3.0, text: "元の後半")
        let multiSegmentTranscript = Transcript(
            sourceFileName: "meeting.wav",
            fullText: "元の前半\n元の後半",
            segments: [firstSegment, secondSegment]
        )

        let srtPresenter = StubSavePanelPresenter(url: srtDestination)
        let srtViewModel = makeTestMainWindowViewModel(
            fileAccess: SecurityScopedFileAccess(),
            savePanelPresenter: srtPresenter,
            settings: AppSettings()
        )
        srtViewModel.restoreTranscript(multiSegmentTranscript)
        srtViewModel.updateTranscriptText("編集後の前半\n編集後の後半")
        srtViewModel.exportTranscript(format: .srt)

        await waitUntil { srtViewModel.toast != nil }
        XCTAssertEqual(srtPresenter.receivedAllowedFileExtensions, ["srt"])
        XCTAssertTrue(srtPresenter.receivedDefaultFileName?.hasSuffix(".srt") == true)
        let srtContent = try String(contentsOf: srtDestination, encoding: .utf8)
        let expectedSRT = """
            1
            00:00:00,000 --> 00:00:01,500
            編集後の前半

            2
            00:00:01,500 --> 00:00:03,000
            編集後の後半
            """
        XCTAssertEqual(srtContent, expectedSRT)
        let srtCommitted = try XCTUnwrap(srtViewModel.currentTranscript)
        XCTAssertEqual(srtCommitted.segments.count, 2)
        XCTAssertEqual(srtCommitted.segments.map(\.id), [firstSegment.id, secondSegment.id])
        XCTAssertEqual(srtCommitted.segments.map(\.text), ["編集後の前半", "編集後の後半"])
        XCTAssertEqual(srtCommitted.segments.map(\.startTime), [0, 1.5])
        XCTAssertEqual(srtCommitted.segments.map(\.endTime), [1.5, 3.0])

        let txtViewModel = makeTestMainWindowViewModel(
            fileAccess: SecurityScopedFileAccess(),
            savePanelPresenter: StubSavePanelPresenter(url: txtDestination),
            settings: AppSettings()
        )
        txtViewModel.restoreTranscript(multiSegmentTranscript)
        txtViewModel.updateTranscriptText("編集後の前半\n編集後の後半")
        txtViewModel.exportTranscript(format: .txt)

        await waitUntil { txtViewModel.toast != nil }
        XCTAssertEqual(try String(contentsOf: txtDestination, encoding: .utf8), "編集後の前半\n編集後の後半")
        let txtCommitted = try XCTUnwrap(txtViewModel.currentTranscript)
        XCTAssertEqual(txtCommitted.segments.count, 2)
        XCTAssertEqual(txtCommitted.segments.map(\.id), [firstSegment.id, secondSegment.id])
        XCTAssertEqual(txtCommitted.segments.map(\.text), ["編集後の前半", "編集後の後半"])
        XCTAssertEqual(txtCommitted.segments.map(\.startTime), [0, 1.5])
        XCTAssertEqual(txtCommitted.segments.map(\.endTime), [1.5, 3.0])
    }

    func testExportWriteRunsOffMainThread() async throws {
        let destination = tempRoot.appendingPathComponent("result.txt")
        let exportService = ThreadRecordingExportService()
        let viewModel = makeTestMainWindowViewModel(
            exportService: exportService,
            fileAccess: SecurityScopedFileAccess(),
            savePanelPresenter: StubSavePanelPresenter(url: destination),
            settings: AppSettings()
        )
        viewModel.currentTranscript = originalTranscript
        viewModel.baselineTranscriptText = originalTranscript.fullText
        viewModel.transcriptText = editedText

        viewModel.exportTranscript(format: .txt)

        await waitUntil { exportService.didWrite }
        XCTAssertEqual(exportService.wasMainThread, false)
        await waitUntil { viewModel.toast != nil }
    }

    func testExportCompletionDoesNotOverwriteNewerEdits() async throws {
        let destination = tempRoot.appendingPathComponent("result.txt")
        let exportService = BlockingExportService()
        let viewModel = makeTestMainWindowViewModel(
            exportService: exportService,
            fileAccess: SecurityScopedFileAccess(),
            savePanelPresenter: StubSavePanelPresenter(url: destination),
            settings: AppSettings()
        )
        viewModel.currentTranscript = originalTranscript
        viewModel.baselineTranscriptText = originalTranscript.fullText
        viewModel.transcriptText = editedText
        let newerText = "エクスポート中に編集した文字起こし"

        viewModel.exportTranscript(format: .txt)
        await waitUntil { exportService.didStart }
        viewModel.updateTranscriptText(newerText)
        XCTAssertNil(viewModel.toast)
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertNil(UserDefaults.standard.data(forKey: SecurityScopedFileAccess.lastExportDirectoryKey))
        exportService.finish()
        await waitUntil { viewModel.toast != nil }

        XCTAssertNotNil(UserDefaults.standard.data(forKey: SecurityScopedFileAccess.lastExportDirectoryKey))
        XCTAssertEqual(viewModel.transcriptText, newerText)
        XCTAssertEqual(viewModel.currentTranscript?.fullText, newerText)
        XCTAssertEqual(viewModel.baselineTranscriptText, originalTranscript.fullText)
        XCTAssertTrue(viewModel.hasUnsavedChanges)
    }

    func testFailedExportDoesNotOverwriteEditsMadeDuringWrite() async throws {
        let destination = tempRoot.appendingPathComponent("result.txt")
        let exportService = BlockingExportService()
        let viewModel = makeTestMainWindowViewModel(
            exportService: exportService,
            fileAccess: SecurityScopedFileAccess(),
            savePanelPresenter: StubSavePanelPresenter(url: destination),
            settings: AppSettings()
        )
        viewModel.currentTranscript = originalTranscript
        viewModel.baselineTranscriptText = originalTranscript.fullText
        viewModel.transcriptText = editedText
        let newerText = "失敗する書き出し中に編集した文字起こし"

        viewModel.exportTranscript(format: .txt)
        await waitUntil { exportService.didStart }
        viewModel.updateTranscriptText(newerText)
        exportService.finish(throwing: ExportTestFailure())
        await waitUntil { viewModel.inlineErrorMessage != nil }

        XCTAssertEqual(viewModel.transcriptText, newerText)
        XCTAssertEqual(viewModel.currentTranscript?.fullText, newerText)
        XCTAssertEqual(viewModel.baselineTranscriptText, originalTranscript.fullText)
        XCTAssertTrue(viewModel.hasUnsavedChanges)
        XCTAssertTrue(viewModel.canRetryError)
        XCTAssertNil(viewModel.toast)
    }

    func testStartingAnotherExportCancelsPreviousCompletionNotification() async throws {
        let destination = tempRoot.appendingPathComponent("result.txt")
        let exportService = BlockingExportService()
        let viewModel = makeTestMainWindowViewModel(
            exportService: exportService,
            fileAccess: SecurityScopedFileAccess(),
            savePanelPresenter: StubSavePanelPresenter(url: destination),
            settings: AppSettings()
        )
        viewModel.currentTranscript = originalTranscript
        viewModel.baselineTranscriptText = originalTranscript.fullText
        viewModel.transcriptText = editedText

        viewModel.exportTranscript(format: .txt)
        await waitUntil { exportService.startCount == 1 }
        let firstExportTask = viewModel.exportTask
        viewModel.exportTranscript(format: .txt)
        await waitUntil { exportService.startCount == 2 }

        XCTAssertTrue(firstExportTask?.isCancelled == true)
        exportService.finish(0)
        await firstExportTask?.value
        XCTAssertNil(viewModel.toast)

        exportService.finish(1)
        await waitUntil { viewModel.toast != nil }
        XCTAssertNotNil(viewModel.toast)
    }

    func testExportCompletionDoesNotCommitAfterDocumentSwitchWithSameText() async throws {
        let destination = tempRoot.appendingPathComponent("result.txt")
        let exportService = BlockingExportService()
        let viewModel = makeTestMainWindowViewModel(
            exportService: exportService,
            fileAccess: SecurityScopedFileAccess(),
            savePanelPresenter: StubSavePanelPresenter(url: destination),
            settings: AppSettings()
        )
        viewModel.currentTranscript = originalTranscript
        viewModel.baselineTranscriptText = originalTranscript.fullText
        viewModel.transcriptText = editedText
        let replacement = Transcript(sourceFileName: "other.wav", fullText: editedText)

        viewModel.exportTranscript(format: .txt)
        await waitUntil { exportService.didStart }
        viewModel.restoreTranscript(replacement)
        exportService.finish()
        await waitUntil { viewModel.toast != nil }

        XCTAssertEqual(viewModel.currentTranscript?.id, replacement.id)
        XCTAssertEqual(viewModel.baselineTranscriptText, editedText)
    }

    func testSavePanelContentTypesKeepUnknownTextExtension() {
        let types = NSSavePanelPresenter.allowedContentTypes(forExtensions: ["srt"])

        XCTAssertEqual(types.count, 1)
        XCTAssertNotEqual(types.first, .plainText)
        XCTAssertEqual(types.first?.preferredFilenameExtension, "srt")
        XCTAssertTrue(types.first?.conforms(to: .text) == true)
    }

    private func waitUntil(
        timeout: TimeInterval = 2,
        condition: @escaping () -> Bool
    ) async {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try? await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Timed out waiting for export state")
    }

    private func makeViewModel(exportURL: URL?) -> MainWindowViewModel {
        let viewModel = makeTestMainWindowViewModel(
            fileAccess: SecurityScopedFileAccess(),
            savePanelPresenter: StubSavePanelPresenter(url: exportURL),
            settings: AppSettings()
        )
        viewModel.restoreTranscript(originalTranscript)
        viewModel.transcriptText = editedText
        return viewModel
    }

    private func assertUnsavedStateUnchanged(
        _ viewModel: MainWindowViewModel,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        XCTAssertEqual(viewModel.currentTranscript?.id, originalTranscript.id, file: file, line: line)
        XCTAssertEqual(viewModel.currentTranscript?.fullText, originalTranscript.fullText, file: file, line: line)
        XCTAssertEqual(viewModel.currentTranscript?.updatedAt, originalTranscript.updatedAt, file: file, line: line)
        XCTAssertEqual(viewModel.baselineTranscriptText, originalTranscript.fullText, file: file, line: line)
        XCTAssertEqual(viewModel.transcriptText, editedText, file: file, line: line)
        XCTAssertTrue(viewModel.hasUnsavedChanges, file: file, line: line)
    }
}

private struct ExportTestFailure: Error {}

private final class BlockingExportService: TranscriptExporting, @unchecked Sendable {
    private let lock = NSLock()
    private var semaphores: [DispatchSemaphore] = []
    private var finishErrors: [Int: Error] = [:]
    private var startedCount = 0

    var didStart: Bool {
        startCount > 0
    }

    var startCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return startedCount
    }

    func write(transcript: Transcript, format: ExportFormat, to url: URL) throws {
        lock.lock()
        let index = startedCount
        startedCount += 1
        let semaphore = DispatchSemaphore(value: 0)
        semaphores.append(semaphore)
        lock.unlock()

        semaphore.wait()

        lock.lock()
        let error = finishErrors[index]
        lock.unlock()
        if let error {
            throw error
        }
    }

    func finish(_ index: Int = 0, throwing error: Error? = nil) {
        lock.lock()
        if let error {
            finishErrors[index] = error
        }
        let semaphore = semaphores[index]
        lock.unlock()
        semaphore.signal()
    }
}

private final class ThreadRecordingExportService: TranscriptExporting, @unchecked Sendable {
    private let lock = NSLock()
    private var recordedDidWrite = false
    private var recordedWasMainThread: Bool?

    var didWrite: Bool {
        lock.lock()
        defer { lock.unlock() }
        return recordedDidWrite
    }

    var wasMainThread: Bool? {
        lock.lock()
        defer { lock.unlock() }
        return recordedWasMainThread
    }

    func write(transcript: Transcript, format: ExportFormat, to url: URL) throws {
        let isMainThread = Thread.isMainThread
        lock.lock()
        recordedDidWrite = true
        recordedWasMainThread = isMainThread
        lock.unlock()
    }
}

@MainActor
private final class StubSavePanelPresenter: SavePanelPresenting {
    let url: URL?
    private(set) var receivedDefaultFileName: String?
    private(set) var receivedAllowedFileExtensions: [String]?
    private(set) var receivedInitialDirectoryURL: URL?

    init(url: URL?) {
        self.url = url
    }

    func presentSavePanel(defaultFileName: String, allowedFileExtensions: [String], initialDirectoryURL: URL?) -> URL? {
        receivedDefaultFileName = defaultFileName
        receivedAllowedFileExtensions = allowedFileExtensions
        receivedInitialDirectoryURL = initialDirectoryURL
        return url
    }
}
