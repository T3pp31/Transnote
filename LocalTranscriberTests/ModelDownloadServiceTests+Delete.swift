import XCTest

@testable import LocalTranscriber

extension ModelDownloadServiceTests {
    func testDeleteModelInvalidatesCachedDirectoriesAndPreservesOtherModels() throws {
        let baseFolder = try makeModelFolder("openai_whisper-base")
        let tinyFolder = try makeModelFolder("openai_whisper-tiny")

        // 削除前に候補ディレクトリのキャッシュを構築する。
        XCTAssertTrue(availability.isDownloaded(whisperKitModelName: "base"))
        XCTAssertEqual(availability.variantDirectories(named: "base").count, 1)

        try service.deleteModel(whisperKitModelName: "base")

        XCTAssertFalse(FileManager.default.fileExists(atPath: baseFolder.path))
        // modelFolder は毎回必須ファイルを検証するため、nil の確認だけでは
        // キャッシュ無効化漏れを検出できない。候補一覧からも即時に除外されることを確認する。
        XCTAssertTrue(availability.variantDirectories(named: "base").isEmpty)
        XCTAssertNil(availability.modelFolder(for: "base"))
        XCTAssertTrue(FileManager.default.fileExists(atPath: tinyFolder.path))
        XCTAssertTrue(availability.isDownloaded(whisperKitModelName: "tiny"))
    }

    func testDeleteModelDoesNothingWhenModelIsNotDownloaded() throws {
        let tinyFolder = try makeModelFolder("openai_whisper-tiny")
        XCTAssertTrue(availability.isDownloaded(whisperKitModelName: "tiny"))

        XCTAssertNoThrow(try service.deleteModel(whisperKitModelName: "base"))

        XCTAssertTrue(FileManager.default.fileExists(atPath: tinyFolder.path))
        XCTAssertTrue(availability.isDownloaded(whisperKitModelName: "tiny"))
        XCTAssertNil(availability.modelFolder(for: "base"))
    }

    func testDeleteModelPropagatesRemovalErrorAndPreservesModel() throws {
        let folder = try makeModelFolder("openai_whisper-base")
        XCTAssertTrue(availability.isDownloaded(whisperKitModelName: "base"))
        let failingService = ModelDownloadService(
            modelsRoot: temporaryRoot,
            modelAvailability: availability,
            fileManager: ModelDeletionFailingFileManager(),
            sleepClock: ContinuousSleepClock()
        )

        XCTAssertThrowsError(try failingService.deleteModel(whisperKitModelName: "base")) { error in
            let nsError = error as NSError
            XCTAssertEqual(nsError.domain, NSCocoaErrorDomain)
            XCTAssertEqual(nsError.code, NSFileWriteNoPermissionError)
        }

        XCTAssertTrue(FileManager.default.fileExists(atPath: folder.path))
        XCTAssertTrue(availability.isDownloaded(whisperKitModelName: "base"))
    }
}
