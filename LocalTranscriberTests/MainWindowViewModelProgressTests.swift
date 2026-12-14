import XCTest

@testable import LocalTranscriber

@MainActor
final class MainWindowViewModelProgressTests: XCTestCase {
    var audioURL: URL!
    var isolatedRoot: URL!
    var defaultsSuiteName: String!
    var isolatedDefaults: UserDefaults!
    var isolatedSettings: AppSettings!
    var isolatedHistoryStore: HistoryStore!
    var viewModel: MainWindowViewModel!

    override func setUpWithError() throws {
        isolatedRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: isolatedRoot, withIntermediateDirectories: true)
        audioURL = isolatedRoot.appendingPathComponent("\(UUID().uuidString).wav")
        XCTAssertTrue(FileManager.default.createFile(atPath: audioURL.path, contents: Data(count: 64)))

        defaultsSuiteName = "MainWindowViewModelProgressTests.\(UUID().uuidString)"
        isolatedDefaults = UserDefaults(suiteName: defaultsSuiteName)
        isolatedSettings = AppSettings(defaults: isolatedDefaults)
        isolatedHistoryStore = HistoryStore(
            historyRoot: isolatedRoot.appendingPathComponent("History", isDirectory: true),
            temporaryRoot: isolatedRoot.appendingPathComponent("TempTranscripts", isDirectory: true)
        )
    }

    override func tearDownWithError() throws {
        viewModel?.cancelCurrentOperation()
        if let defaultsSuiteName {
            isolatedDefaults?.removePersistentDomain(forName: defaultsSuiteName)
        }
        try? FileManager.default.removeItem(at: isolatedRoot)
    }

    func makeIsolatedViewModel(
        transcriber: any Transcriber = WhisperKitTranscriber(),
        modelsRoot: URL? = nil,
        modelAvailability: ModelAvailabilityService? = nil,
        modelDownloadService: (any ModelDownloading)? = nil,
        historyStore: (any TranscriptHistoryStoring)? = nil,
        startupCleanup: @escaping @Sendable () async -> Void = {}
    ) -> MainWindowViewModel {
        let root = modelsRoot ?? isolatedRoot.appendingPathComponent("Models", isDirectory: true)
        let availability = modelAvailability ?? ModelAvailabilityService(modelsRoot: root)
        return makeTestMainWindowViewModel(
            transcriber: transcriber,
            audioImportService: AudioImportService(
                importsRoot: isolatedRoot.appendingPathComponent("Imports", isDirectory: true)),
            fileAccess: SecurityScopedFileAccess(),
            settings: isolatedSettings,
            modelAvailability: availability,
            modelDownloadService: modelDownloadService
                ?? ModelDownloadService(
                    modelsRoot: root, modelAvailability: availability, sleepClock: ContinuousSleepClock()),
            historyStore: historyStore ?? isolatedHistoryStore,
            startupCleanup: startupCleanup
        )
    }

    // MARK: - Full Text & segment synchronization (#195)

    func configureForTranscription() {
        isolatedSettings.selectedModelID = "base"
        viewModel.selectedFile = AudioFileInfo(
            url: audioURL,
            fileName: audioURL.lastPathComponent,
            fileExtension: "wav",
            fileSizeBytes: 64
        )
        viewModel.downloadedModelIDs = ["base"]
    }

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
}

struct FailingProgressTranscriber: Transcriber {
    func transcribe(
        _ job: TranscriptionJob,
        progressHandler: (@Sendable (TranscriptionProgressUpdate) -> Void)?
    ) async throws -> Transcript {
        throw AppError.transcriptionFailed("Test transcription failure")
    }

    func cancel(jobID: UUID) async {}
}

final class MockProgressTranscriber: Transcriber, @unchecked Sendable {
    private let partialTexts: [String]
    private let finalText: String
    private let delayNanoseconds: UInt64
    private let finalDelayNanoseconds: UInt64
    private let progressGates: [ProgressGate]
    private var activeTasks: [UUID: Task<Transcript, Error>] = [:]
    private var cancelledJobIDs: Set<UUID> = []
    private let lock = NSLock()
    private var emittedPartialTexts = 0
    private var transcribeCalls = 0

    init(
        partialTexts: [String],
        finalText: String,
        delayNanoseconds: UInt64,
        finalDelayNanoseconds: UInt64 = 0,
        progressGates: [ProgressGate] = []
    ) {
        self.partialTexts = partialTexts
        self.finalText = finalText
        self.delayNanoseconds = delayNanoseconds
        self.finalDelayNanoseconds = finalDelayNanoseconds
        self.progressGates = progressGates
    }

    var partialTextCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return emittedPartialTexts
    }

    var transcribeCallCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return transcribeCalls
    }

    func transcribe(
        _ job: TranscriptionJob,
        progressHandler: (@Sendable (TranscriptionProgressUpdate) -> Void)?
    ) async throws -> Transcript {
        try await withTaskCancellationHandler {
            lock.lock()
            transcribeCalls += 1
            if cancelledJobIDs.contains(job.id) {
                lock.unlock()
                throw CancellationError()
            }
            lock.unlock()

            let task = Task<Transcript, Error> {
                for (index, text) in partialTexts.enumerated() {
                    try Task.checkCancellation()
                    lock.lock()
                    let isCancelled = cancelledJobIDs.contains(job.id)
                    lock.unlock()
                    if isCancelled {
                        throw CancellationError()
                    }
                    lock.lock()
                    emittedPartialTexts += 1
                    lock.unlock()
                    progressHandler?(
                        .make(
                            phase: .transcribing,
                            fraction: Double(index + 1) / Double(partialTexts.count + 1),
                            modelDisplayName: job.modelDisplayName,
                            partialText: text
                        )
                    )
                    if index < progressGates.count {
                        await progressGates[index].wait()
                    }
                    try await Task.sleep(nanoseconds: delayNanoseconds)
                }

                if finalDelayNanoseconds > 0 {
                    try await Task.sleep(nanoseconds: finalDelayNanoseconds)
                }

                try Task.checkCancellation()
                lock.lock()
                let isCancelled = cancelledJobIDs.contains(job.id)
                lock.unlock()
                if isCancelled {
                    throw CancellationError()
                }
                return Transcript(
                    sourceFileName: job.sourceFileName,
                    fullText: finalText
                )
            }

            lock.lock()
            activeTasks[job.id] = task
            lock.unlock()

            defer {
                lock.lock()
                activeTasks.removeValue(forKey: job.id)
                cancelledJobIDs.remove(job.id)
                lock.unlock()
            }

            return try await task.value
        } onCancel: {
            cancel(jobID: job.id)
        }
    }

    func cancel(jobID: UUID) {
        lock.lock()
        cancelledJobIDs.insert(jobID)
        let task = activeTasks[jobID]
        lock.unlock()
        task?.cancel()
    }
}

struct PartialThenFailingTranscriber: Transcriber {
    let partialText: String
    let failureGate: ProgressGate

    func transcribe(
        _ job: TranscriptionJob,
        progressHandler: (@Sendable (TranscriptionProgressUpdate) -> Void)?
    ) async throws -> Transcript {
        progressHandler?(
            .make(
                phase: .transcribing,
                fraction: 0.5,
                modelDisplayName: job.modelDisplayName,
                partialText: partialText
            )
        )
        await failureGate.wait()
        throw AppError.transcriptionFailed("Test transcription failure")
    }

    func cancel(jobID: UUID) async {}
}

final class ProgressGate: @unchecked Sendable {
    private let lock = NSLock()
    private var continuations: [CheckedContinuation<Void, Never>] = []
    private var opened = false

    func wait() async {
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            lock.lock()
            if opened {
                continuation.resume()
            } else {
                continuations.append(continuation)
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

final class DownloadAttemptBox: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    @discardableResult
    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}
