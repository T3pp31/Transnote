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

    func testFailedWritePreservesUnsavedChangesAndRetryCommitsLatestEdits() throws {
        // 存在しない親ディレクトリで、権限や空き容量に依存せず実際の write を失敗させる。
        let destination = tempRoot.appendingPathComponent("missing/result.txt")
        let viewModel = makeViewModel(exportURL: destination)
        XCTAssertTrue(viewModel.hasUnsavedChanges)

        viewModel.exportTranscript(format: .txt)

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

        XCTAssertEqual(try String(contentsOf: destination, encoding: .utf8), latestText)
        XCTAssertEqual(viewModel.currentTranscript?.fullText, latestText)
        XCTAssertNotEqual(viewModel.currentTranscript?.updatedAt, originalTranscript.updatedAt)
        XCTAssertEqual(viewModel.baselineTranscriptText, latestText)
        XCTAssertFalse(viewModel.hasUnsavedChanges)
        XCTAssertNil(viewModel.errorMessage)
        XCTAssertNotNil(viewModel.toast)
    }

    func testSuccessfulExportCommitsTheWrittenTranscript() throws {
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
        viewModel.currentTranscript = segmentedTranscript
        viewModel.baselineTranscriptText = segmentedTranscript.fullText
        viewModel.transcriptText = editedMultiLineText

        viewModel.exportTranscript(format: .json)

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

    func testFullTextEditIsReflectedInBothTXTAndSRTExports() throws {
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

        XCTAssertEqual(try String(contentsOf: txtDestination, encoding: .utf8), "編集後の前半\n編集後の後半")
        let txtCommitted = try XCTUnwrap(txtViewModel.currentTranscript)
        XCTAssertEqual(txtCommitted.segments.count, 2)
        XCTAssertEqual(txtCommitted.segments.map(\.id), [firstSegment.id, secondSegment.id])
        XCTAssertEqual(txtCommitted.segments.map(\.text), ["編集後の前半", "編集後の後半"])
        XCTAssertEqual(txtCommitted.segments.map(\.startTime), [0, 1.5])
        XCTAssertEqual(txtCommitted.segments.map(\.endTime), [1.5, 3.0])
    }

    private func makeViewModel(exportURL: URL?) -> MainWindowViewModel {
        let viewModel = makeTestMainWindowViewModel(
            fileAccess: SecurityScopedFileAccess(),
            savePanelPresenter: StubSavePanelPresenter(url: exportURL),
            settings: AppSettings()
        )
        viewModel.currentTranscript = originalTranscript
        viewModel.baselineTranscriptText = originalTranscript.fullText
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
