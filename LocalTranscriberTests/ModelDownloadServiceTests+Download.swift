import XCTest

@testable import LocalTranscriber

extension ModelDownloadServiceTests {
    func testDownloadIfNeededReturnsExistingPathWithoutNetwork() async throws {
        let variantFolder =
            temporaryRoot
            .appendingPathComponent("models/openai_whisper-base", isDirectory: true)
        try FileManager.default.createDirectory(at: variantFolder, withIntermediateDirectories: true)
        for name in ["MelSpectrogram", "AudioEncoder", "TextDecoder"] {
            let fileURL = variantFolder.appendingPathComponent("\(name).mlmodelc")
            FileManager.default.createFile(atPath: fileURL.path, contents: Data("model".utf8))
        }

        let path = try await service.downloadIfNeeded(
            whisperKitModelName: "base",
            modelDisplayName: "Base"
        )

        XCTAssertEqual(
            path.resolvingSymlinksInPath().path,
            variantFolder.resolvingSymlinksInPath().path
        )
        XCTAssertTrue(availability.isDownloaded(whisperKitModelName: "base"))
    }

    func testDownloadIfNeededCleansUpImmediatelyOnNonRetryableErrorAndInvalidFolder() async throws {
        let createdPartial = temporaryRoot.appendingPathComponent(
            "models/openai_whisper-base",
            isDirectory: true
        )
        let attempts = AttemptCounter()
        let nonRetryableService = ModelDownloadService(
            modelsRoot: temporaryRoot,
            modelAvailability: availability,
            downloadModel: { _, _, _ in
                attempts.increment()
                try FileManager.default.createDirectory(at: createdPartial, withIntermediateDirectories: true)
                throw AppError.fileAccessDenied
            },
            retryDelayNanoseconds: { _ in 0 },
            sleepClock: ContinuousSleepClock()
        )

        do {
            _ = try await nonRetryableService.downloadIfNeeded(whisperKitModelName: "base", modelDisplayName: "Base")
            XCTFail("Expected non-retryable error")
        } catch AppError.fileAccessDenied {
            // expected
        }
        XCTAssertEqual(attempts.value, 1)
        XCTAssertFalse(FileManager.default.fileExists(atPath: createdPartial.path))

        // 取得後にファイル構成が不正な場合も新規フォルダを削除する。
        let invalidFolder = temporaryRoot.appendingPathComponent(
            "models/invalid/openai_whisper-base",
            isDirectory: true
        )
        let invalidResultService = ModelDownloadService(
            modelsRoot: temporaryRoot,
            modelAvailability: availability,
            downloadModel: { _, _, _ in
                try FileManager.default.createDirectory(at: invalidFolder, withIntermediateDirectories: true)
                return invalidFolder
            },
            retryDelayNanoseconds: { _ in 0 },
            sleepClock: ContinuousSleepClock()
        )

        do {
            _ = try await invalidResultService.downloadIfNeeded(whisperKitModelName: "base", modelDisplayName: "Base")
            XCTFail("Expected validation failure")
        } catch AppError.transcriptionFailed {
            // expected
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: invalidFolder.path))
    }

    func testDownloadIfNeededPreservesStagingAcrossRetryAndSucceedsOnSecondAttempt() async throws {
        let stagingFolder = temporaryRoot.appendingPathComponent(
            ".cache/huggingface/download/openai_whisper-base",
            isDirectory: true
        )
        let finalFolder = temporaryRoot.appendingPathComponent(
            "models/openai_whisper-base",
            isDirectory: true
        )
        let attempts = AttemptCounter()
        let stagingExistedOnRetry = LockedFlag()

        let service = ModelDownloadService(
            modelsRoot: temporaryRoot,
            modelAvailability: availability,
            downloadModel: { _, _, _ in
                let currentAttempt = attempts.increment()
                if currentAttempt == 1 {
                    try FileManager.default.createDirectory(at: stagingFolder, withIntermediateDirectories: true)
                    throw URLError(.networkConnectionLost)
                }
                stagingExistedOnRetry.set(FileManager.default.fileExists(atPath: stagingFolder.path))
                try FileManager.default.createDirectory(at: finalFolder, withIntermediateDirectories: true)
                for name in ["MelSpectrogram", "AudioEncoder", "TextDecoder"] {
                    try Data("model".utf8).write(to: finalFolder.appendingPathComponent("\(name).mlmodelc"))
                }
                return finalFolder
            },
            verifyModelIntegrity: { _, _ in },
            retryDelayNanoseconds: { _ in 0 },
            sleepClock: ContinuousSleepClock()
        )

        let result = try await service.downloadIfNeeded(whisperKitModelName: "base", modelDisplayName: "Base")

        XCTAssertEqual(attempts.value, 2)
        XCTAssertTrue(stagingExistedOnRetry.value, "再試行中に再開用ステージングフォルダを削除してはならない")
        XCTAssertEqual(result.resolvingSymlinksInPath().path, finalFolder.resolvingSymlinksInPath().path)
        XCTAssertTrue(availability.isDownloaded(whisperKitModelName: "base"))
    }

    func testDownloadIfNeededReplacesInvalidCachedModelAndPassesVariantAndPathToVerifier() async throws {
        let existingFolder = try makeModelFolder("openai_whisper-base")
        let attempts = AttemptCounter()
        let verifierCalls = IntegrityVerifierCallRecorder()

        let service = ModelDownloadService(
            modelsRoot: temporaryRoot,
            modelAvailability: availability,
            downloadModel: { _, _, _ in
                attempts.increment()
                try FileManager.default.createDirectory(at: existingFolder, withIntermediateDirectories: true)
                for name in ["MelSpectrogram", "AudioEncoder", "TextDecoder"] {
                    try Data("model".utf8).write(to: existingFolder.appendingPathComponent("\(name).mlmodelc"))
                }
                return existingFolder
            },
            verifyModelIntegrity: { variant, path in
                if verifierCalls.record(variant: variant, path: path) == 1 {
                    throw ModelIntegrityError.hashMismatch("config.json")
                }
            },
            retryDelayNanoseconds: { _ in 0 },
            sleepClock: ContinuousSleepClock()
        )

        let result = try await service.downloadIfNeeded(whisperKitModelName: "base", modelDisplayName: "Base")

        XCTAssertEqual(result.resolvingSymlinksInPath().path, existingFolder.resolvingSymlinksInPath().path)
        XCTAssertEqual(attempts.value, 1)
        XCTAssertEqual(verifierCalls.count, 2)
        XCTAssertEqual(verifierCalls.variants, ["base", "base"])
        let expectedFolderPath = IntegrityVerifierCallRecorder.normalizedPath(existingFolder.path)
        XCTAssertEqual(verifierCalls.paths.last, expectedFolderPath)
        XCTAssertTrue(verifierCalls.paths.first?.hasSuffix("/openai_whisper-base") == true)
        XCTAssertTrue(FileManager.default.fileExists(atPath: existingFolder.path))
    }

    func testDownloadIfNeededKeepsDownloadedModelWhenIntegrityValidationIsCancelled() async throws {
        let finalFolder = temporaryRoot.appendingPathComponent("models/openai_whisper-base", isDirectory: true)
        let service = ModelDownloadService(
            modelsRoot: temporaryRoot,
            modelAvailability: availability,
            downloadModel: { _, _, _ in
                try FileManager.default.createDirectory(at: finalFolder, withIntermediateDirectories: true)
                for name in ["MelSpectrogram", "AudioEncoder", "TextDecoder"] {
                    try Data("model".utf8).write(to: finalFolder.appendingPathComponent("\(name).mlmodelc"))
                }
                return finalFolder
            },
            verifyModelIntegrity: { _, _ in
                throw CancellationError()
            },
            retryDelayNanoseconds: { _ in 0 },
            sleepClock: ContinuousSleepClock()
        )

        do {
            _ = try await service.downloadIfNeeded(whisperKitModelName: "base", modelDisplayName: "Base")
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            // expected
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: finalFolder.path))
    }

    func testDownloadIfNeededRemovesDownloadWhenIntegrityValidationFails() async throws {
        let finalFolder = temporaryRoot.appendingPathComponent("models/openai_whisper-base", isDirectory: true)
        let service = ModelDownloadService(
            modelsRoot: temporaryRoot,
            modelAvailability: availability,
            downloadModel: { _, _, _ in
                try FileManager.default.createDirectory(at: finalFolder, withIntermediateDirectories: true)
                for name in ["MelSpectrogram", "AudioEncoder", "TextDecoder"] {
                    try Data("model".utf8).write(to: finalFolder.appendingPathComponent("\(name).mlmodelc"))
                }
                return finalFolder
            },
            verifyModelIntegrity: { _, _ in
                throw ModelIntegrityError.hashMismatch("config.json")
            },
            retryDelayNanoseconds: { _ in 0 },
            sleepClock: ContinuousSleepClock()
        )

        do {
            _ = try await service.downloadIfNeeded(whisperKitModelName: "base", modelDisplayName: "Base")
            XCTFail("Expected integrity validation failure")
        } catch AppError.transcriptionFailed(let message) {
            let expectedMessage = L(
                "ダウンロードしたモデルの整合性検証に失敗しました。"
                    + "配布元のモデル更新にアプリが追従していない可能性があります。アプリの更新を確認してください。"
            )
            XCTAssertEqual(message, expectedMessage)
        }

        XCTAssertFalse(FileManager.default.fileExists(atPath: finalFolder.path))
    }
}
