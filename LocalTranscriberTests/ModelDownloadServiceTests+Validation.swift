import XCTest

@testable import LocalTranscriber

extension ModelDownloadServiceTests {
    func testDiskSpaceCheckRejectsZeroAndOtherCapacitiesBelowMinimum() {
        let minimumRequired: Int64 = 5 * 1024 * 1024 * 1024
        for available in [0, -1, 1, minimumRequired - 1] {
            XCTAssertThrowsError(
                try ModelDownloadService.ensureEnoughDiskSpace(availableCapacity: available),
                "Expected insufficient disk space for \(available) bytes"
            ) { error in
                guard case AppError.transcriptionFailed(let message) = error else {
                    XCTFail("Expected transcriptionFailed, got \(error)")
                    return
                }
                XCTAssertEqual(
                    message,
                    L("モデルのダウンロードに必要な空き容量が不足しています。ディスクの空き容量を確認してください。")
                )
            }
        }
    }

    func testDiskSpaceCheckAcceptsMinimumOrGreaterCapacity() {
        let minimumRequired: Int64 = 5 * 1024 * 1024 * 1024
        for available in [minimumRequired, minimumRequired + 1, Int64.max] {
            XCTAssertNoThrow(
                try ModelDownloadService.ensureEnoughDiskSpace(availableCapacity: available),
                "Expected sufficient disk space for \(available) bytes"
            )
        }
    }

    func testDiskSpaceCheckSkipsUnavailableCapacity() {
        XCTAssertNoThrow(try ModelDownloadService.ensureEnoughDiskSpace(availableCapacity: nil))
    }

    func testValidateModelFolderRejectsBundleWithZeroBytePayload() throws {
        let partialFolder = temporaryRoot.appendingPathComponent("openai_whisper-base", isDirectory: true)
        try FileManager.default.createDirectory(at: partialFolder, withIntermediateDirectories: true)
        for name in ["MelSpectrogram", "AudioEncoder", "TextDecoder"] {
            let bundle = partialFolder.appendingPathComponent("\(name).mlmodelc", isDirectory: true)
            try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
            let payload = bundle.appendingPathComponent("coremldata.bin")
            FileManager.default.createFile(atPath: payload.path, contents: Data())
            let filler = bundle.appendingPathComponent("weights.bin")
            FileManager.default.createFile(atPath: filler.path, contents: Data(count: 200 * 1024))
        }

        XCTAssertFalse(availability.validateModelFolder(partialFolder))
        XCTAssertFalse(availability.isDownloaded(whisperKitModelName: "base"))
    }

    func testValidateModelFolderAcceptsBundleWithNonZeroPayloadAndSize() throws {
        let completeFolder = temporaryRoot.appendingPathComponent("openai_whisper-base", isDirectory: true)
        try FileManager.default.createDirectory(at: completeFolder, withIntermediateDirectories: true)
        for name in ["MelSpectrogram", "AudioEncoder", "TextDecoder"] {
            let bundle = completeFolder.appendingPathComponent("\(name).mlmodelc", isDirectory: true)
            try FileManager.default.createDirectory(at: bundle, withIntermediateDirectories: true)
            let payload = bundle.appendingPathComponent("coremldata.bin")
            FileManager.default.createFile(atPath: payload.path, contents: Data("coreml".utf8))
            let filler = bundle.appendingPathComponent("weights.bin")
            FileManager.default.createFile(atPath: filler.path, contents: Data(count: 200 * 1024))
        }

        XCTAssertTrue(availability.validateModelFolder(completeFolder))
        XCTAssertTrue(availability.isDownloaded(whisperKitModelName: "base"))
    }
}
