import XCTest

@testable import LocalTranscriber

extension MainWindowViewModelProgressTests {
    func testModelDownloadSuccessPrewarSelectedModelAfterWorkflowFinishes() async throws {
        let modelsRoot = isolatedRoot.appendingPathComponent("PrewarmModels", isDirectory: true)
        try FileManager.default.createDirectory(at: modelsRoot, withIntermediateDirectories: true)
        let availability = ModelAvailabilityService(modelsRoot: modelsRoot)
        let downloadService = ModelDownloadService(
            modelsRoot: modelsRoot,
            modelAvailability: availability,
            downloadModel: { variant, downloadBase, _ in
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
        let transcriber = PrewarmRecordingTranscriber()
        isolatedSettings.selectedModelID = "base"
        viewModel = makeIsolatedViewModel(
            transcriber: transcriber,
            modelsRoot: modelsRoot,
            modelAvailability: availability,
            modelDownloadService: downloadService
        )

        viewModel.downloadSelectedModel()

        try await waitUntil { transcriber.prewarmedModelNames == ["base"] }
        XCTAssertFalse(viewModel.isBusy)
    }
}

private final class PrewarmRecordingTranscriber: Transcriber, @unchecked Sendable {
    private let lock = NSLock()
    private var modelNames: [String] = []

    var prewarmedModelNames: [String] {
        lock.lock()
        defer { lock.unlock() }
        return modelNames
    }

    func transcribe(
        _: TranscriptionJob,
        progressHandler _: (@Sendable (TranscriptionProgressUpdate) -> Void)?
    ) async throws -> Transcript {
        throw AppError.transcriptionFailed("transcription is not used by this test")
    }

    func cancel(jobID _: UUID) async {}

    func prewarmModel(modelName: String, modelDisplayName _: String?) async {
        lock.lock()
        modelNames.append(modelName)
        lock.unlock()
    }
}
