import XCTest

@testable import LocalTranscriber

@MainActor
final class MainWindowViewModelImportTests: XCTestCase {
    var importsRoot: URL!
    var sourceRoot: URL!
    var settings: AppSettings!
    var viewModel: MainWindowViewModel!

    override func setUpWithError() throws {
        settings = AppSettings()
        importsRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        sourceRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: importsRoot, withIntermediateDirectories: true)
        try FileManager.default.createDirectory(at: sourceRoot, withIntermediateDirectories: true)

        viewModel = makeTestMainWindowViewModel(
            audioImportService: AudioImportService(importsRoot: importsRoot),
            fileAccess: SecurityScopedFileAccess(),
            settings: settings
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: importsRoot)
        try? FileManager.default.removeItem(at: sourceRoot)
    }

    func seedExistingTranscriptResult() {
        viewModel.currentTranscript = Transcript(
            sourceFileName: "old.wav",
            fullText: "existing text"
        )
        viewModel.transcriptText = "existing text"
    }

    // MARK: - transcription restart confirmation regression (#703)

    func prepareTranscriptionRestart(gate: AsyncGate) async throws -> AudioFileInfo {
        viewModel = makeTestMainWindowViewModel(
            transcriber: MockTranscriber(gate: gate),
            audioImportService: AudioImportService(importsRoot: importsRoot),
            fileAccess: SecurityScopedFileAccess(),
            settings: settings,
            historyStore: HistoryStore(historyRoot: importsRoot.appendingPathComponent("history"))
        )
        settings.selectedModelID = "base"
        viewModel.downloadedModelIDs = ["base"]
        let sourceURL = sourceRoot.appendingPathComponent("restart.wav")
        XCTAssertTrue(FileManager.default.createFile(atPath: sourceURL.path, contents: Data("audio".utf8)))
        viewModel.selectFile(url: sourceURL)
        await viewModel.importTask?.value
        let selectedFile = try XCTUnwrap(viewModel.selectedFile)
        viewModel.restoreTranscript(Transcript(sourceFileName: selectedFile.fileName, fullText: "existing text"))
        return selectedFile
    }

    // MARK: - file change race regression (#246)

    func waitUntil(
        timeoutNanoseconds: UInt64 = 5_000_000_000,
        pollNanoseconds: UInt64 = 10_000_000,
        condition: @escaping () -> Bool
    ) async throws {
        let deadline = DispatchTime.now().uptimeNanoseconds + timeoutNanoseconds
        while DispatchTime.now().uptimeNanoseconds < deadline {
            if condition() {
                return
            }
            try await Task.sleep(nanoseconds: pollNanoseconds)
        }
        XCTFail("Condition not met within timeout")
    }

    // MARK: - drop vs open file panel race (#653)

    func assertStaleTaskIsIgnored(
        completion: SequentialGateTranscriber.Completion,
        completeNewFirst: Bool = false
    ) async throws {
        let oldGate = AsyncGate()
        let newGate = AsyncGate()
        defer {
            oldGate.open()
            newGate.open()
        }
        let oldStarted = expectation(description: "Old transcription started")
        let newStarted = expectation(description: "New transcription started")
        let transcriber = SequentialGateTranscriber(
            gates: [oldGate, newGate],
            started: [oldStarted, newStarted],
            completions: [completion, .success("new result")]
        )
        let vm = makeTestMainWindowViewModel(
            transcriber: transcriber,
            audioImportService: AudioImportService(importsRoot: importsRoot),
            fileAccess: SecurityScopedFileAccess(),
            settings: settings,
            historyStore: HistoryStore(historyRoot: importsRoot.appendingPathComponent("history"))
        )

        settings.selectedModelID = "base"
        vm.downloadedModelIDs = ["base"]
        let sourceURL = sourceRoot.appendingPathComponent("stale-task.wav")
        XCTAssertTrue(FileManager.default.createFile(atPath: sourceURL.path, contents: Data("audio".utf8)))
        vm.selectFile(url: sourceURL)
        await vm.importTask?.value

        vm.startTranscription()
        let oldTask = try XCTUnwrap(vm.transcriptionTask)
        await fulfillment(of: [oldStarted], timeout: 5)
        vm.cancelTranscription()
        XCTAssertFalse(vm.isBusy)

        vm.startTranscription()
        let newTask = try XCTUnwrap(vm.transcriptionTask)
        await fulfillment(of: [newStarted], timeout: 5)
        XCTAssertTrue(vm.isBusy)

        if completeNewFirst {
            newGate.open()
            await newTask.value
        }

        oldGate.open()
        // ViewModel側の後処理まで待ち、yield回数やスケジューラに依存しない。
        await oldTask.value
        XCTAssertEqual(vm.isBusy, !completeNewFirst)
        XCTAssertEqual(vm.currentTranscript?.fullText, completeNewFirst ? "new result" : nil)
        XCTAssertNil(vm.errorMessage)

        newGate.open()
        await newTask.value
        XCTAssertFalse(vm.isBusy)
        XCTAssertEqual(vm.currentTranscript?.fullText, "new result")
        XCTAssertEqual(vm.transcriptText, "new result")
        XCTAssertNil(vm.transcriptionTask)
    }

    // MARK: - Async off-main-thread import & cancellation (#802)
}

final class BlockingImportFileManager: FileManager, @unchecked Sendable {
    private let onCreateTemporaryFile: @Sendable (Bool) -> Void
    private let lock = NSLock()
    private var didBlock = false

    init(onCreateTemporaryFile: @escaping @Sendable (Bool) -> Void) {
        self.onCreateTemporaryFile = onCreateTemporaryFile
        super.init()
    }

    override func createFile(
        atPath path: String,
        contents data: Data?,
        attributes attr: [FileAttributeKey: Any]? = nil
    ) -> Bool {
        let created = super.createFile(atPath: path, contents: data, attributes: attr)
        if path.contains(".tmp-") {
            lock.lock()
            let shouldNotify = !didBlock
            didBlock = true
            lock.unlock()
            if shouldNotify {
                onCreateTemporaryFile(Thread.isMainThread)
            }
        }
        return created
    }
}

// 完了を待機できる非同期ゲート
final class AsyncGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [CheckedContinuation<Void, Never>] = []
    private var opened = false

    func wait() async {
        await withCheckedContinuation { (cont: CheckedContinuation<Void, Never>) in
            lock.lock()
            if opened {
                cont.resume()
            } else {
                continuations.append(cont)
            }
            lock.unlock()
        }
    }

    func open() {
        lock.lock()
        opened = true
        let waiters = continuations
        continuations = []
        lock.unlock()

        for continuation in waiters {
            continuation.resume()
        }
    }
}

// テスト用の Transcriber モック
final class MockTranscriber: Transcriber, @unchecked Sendable {
    private let gate: AsyncGate
    init(gate: AsyncGate) { self.gate = gate }
    func transcribe(_ job: TranscriptionJob, progressHandler: (@Sendable (TranscriptionProgressUpdate) -> Void)?)
        async throws -> Transcript
    {
        await gate.wait()
        return Transcript(sourceFileName: job.sourceFileName, fullText: "done")
    }
    func cancel(jobID: UUID) {}
}

actor SequentialGateTranscriber: Transcriber {
    enum Completion: Sendable {
        case success(String)
        case failure
        case cancelled
    }

    private struct TestFailure: Error {}
    private let gates: [AsyncGate]
    private let started: [XCTestExpectation]
    private let completions: [Completion]
    private var nextIndex = 0

    init(gates: [AsyncGate], started: [XCTestExpectation], completions: [Completion]) {
        self.gates = gates
        self.started = started
        self.completions = completions
    }

    func transcribe(
        _ job: TranscriptionJob,
        progressHandler: (@Sendable (TranscriptionProgressUpdate) -> Void)?
    ) async throws -> Transcript {
        let index = nextIndex
        nextIndex += 1
        started[index].fulfill()
        await gates[index].wait()
        switch completions[index] {
        case .success(let text):
            return Transcript(sourceFileName: job.sourceFileName, fullText: text)
        case .failure:
            throw TestFailure()
        case .cancelled:
            throw CancellationError()
        }
    }

    func cancel(jobID: UUID) {}
}
