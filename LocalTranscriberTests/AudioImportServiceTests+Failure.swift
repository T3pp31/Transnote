import Darwin
import XCTest

@testable import LocalTranscriber

extension AudioImportServiceTests {
    func testImportFileChecksSizeEvenWhenAlreadyInsideImports() throws {
        try FileManager.default.createDirectory(at: importsRoot, withIntermediateDirectories: true)
        let sourceURL = importsRoot.appendingPathComponent("large.wav")
        let content = Data(repeating: 0, count: 11)
        try content.write(to: sourceURL)
        let limitedService = AudioImportService(importsRoot: importsRoot, maxImportFileSizeBytes: 10)

        XCTAssertThrowsError(try limitedService.importFile(from: sourceURL)) { error in
            guard case AppError.fileTooLarge = error else {
                return XCTFail("Expected fileTooLarge, got \(error)")
            }
        }
        XCTAssertEqual(try Data(contentsOf: sourceURL), content, "既存ファイルは削除しない")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: importsRoot.path), ["large.wav"])
    }

    func testImportFileStopsBeforeWritingPastLimitWhenSourceGrowsAfterValidation() throws {
        let sourceURL = try makeSourceRoot().appendingPathComponent("growing.wav")
        try Data("audio".utf8).write(to: sourceURL)
        // バッファサイズを明示注入し、1 チャンクは書き込めるが 2 チャンク目で上限を超える境界を検証する。
        let bufferSize = 1024
        let limit = bufferSize + 10
        let grownContent = Data(repeating: 0x5a, count: limit + 1)
        let growingManager = GrowingSourceFileManager(sourceURL: sourceURL, grownContent: grownContent)
        let limitedService = AudioImportService(
            importsRoot: importsRoot,
            fileManager: growingManager,
            maxImportFileSizeBytes: Int64(limit),
            copyBufferSize: bufferSize
        )

        XCTAssertThrowsError(try limitedService.importFile(from: sourceURL)) { error in
            guard case AppError.fileTooLarge = error else {
                return XCTFail("Expected fileTooLarge, got \(error)")
            }
        }
        XCTAssertEqual(growingManager.removedTemporaryFileSizes.count, 1)
        let partialSize = try XCTUnwrap(growingManager.removedTemporaryFileSizes.first)
        XCTAssertGreaterThan(partialSize, 0)
        XCTAssertLessThanOrEqual(partialSize, Int64(limit), "事後検査ではなく書き込み前に上限を守る")
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: importsRoot.path), [])
        XCTAssertEqual(try Data(contentsOf: sourceURL), grownContent, "ソースは削除・切り詰めしない")
    }

    func testImportFileFailsAndRemovesTemporaryFileWhenWriteMakesNoProgress() throws {
        let sourceURL = try makeSourceRoot().appendingPathComponent("stalled.wav")
        try Data("audio".utf8).write(to: sourceURL)
        let recorder = PartialWriteOutputStreamRecorder(maxBytesPerWrite: 0)
        let stalledService = AudioImportService(
            importsRoot: importsRoot,
            makeOutputStream: { recorder.makeStream(url: $0) }
        )

        XCTAssertThrowsError(try stalledService.importFile(from: sourceURL)) { error in
            guard case AppError.fileAccessDenied = error else {
                return XCTFail("Expected fileAccessDenied, got \(error)")
            }
        }
        XCTAssertEqual(recorder.writeCalls.count, 1)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: importsRoot.path), [])
    }

    func testImportFileAcceptsEmptyFileAtZeroLimit() throws {
        let sourceURL = try makeSourceRoot().appendingPathComponent("empty.wav")
        try Data().write(to: sourceURL)
        let limitedService = AudioImportService(importsRoot: importsRoot, maxImportFileSizeBytes: 0)

        let importedURL = try limitedService.importFile(from: sourceURL)

        XCTAssertEqual(try Data(contentsOf: importedURL), Data())
    }

    func testRemoveFileIfExistsIfFailedDeletesZeroByteFile() throws {
        try FileManager.default.createDirectory(at: importsRoot, withIntermediateDirectories: true)
        let zeroByteURL = importsRoot.appendingPathComponent("partial-zero-byte.m4a")
        XCTAssertTrue(FileManager.default.createFile(atPath: zeroByteURL.path, contents: nil))
        XCTAssertTrue(FileManager.default.fileExists(atPath: zeroByteURL.path))

        service.removeFileIfExistsIfFailed(zeroByteURL)

        XCTAssertFalse(FileManager.default.fileExists(atPath: zeroByteURL.path))
    }

    func testRemoveFileIfExistsIfFailedIsNoOpForMissingFile() {
        let missingURL = importsRoot.appendingPathComponent("missing.m4a")

        // 存在しないパスでも throw せず何もしない
        service.removeFileIfExistsIfFailed(missingURL)

        XCTAssertFalse(FileManager.default.fileExists(atPath: missingURL.path))
    }

    func testImportFileRemovesPartialFileWhenStreamingDestinationCreationFails() throws {
        let failingManager = PartialCreationThenFailFileManager()
        let serviceWithFailingManager = AudioImportService(
            importsRoot: importsRoot,
            fileManager: failingManager
        )

        let sourceRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: sourceRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sourceRoot) }

        let sourceURL = sourceRoot.appendingPathComponent("sample.wav")
        FileManager.default.createFile(atPath: sourceURL.path, contents: Data("audio".utf8))

        let destinationURL = importsRoot.appendingPathComponent("sample.wav")

        XCTAssertThrowsError(try serviceWithFailingManager.importFile(from: sourceURL)) { error in
            guard case AppError.fileAccessDenied = error else {
                XCTFail("Expected fileAccessDenied, got \(error)")
                return
            }
        }

        XCTAssertFalse(
            FileManager.default.fileExists(atPath: destinationURL.path),
            "ストリーミングの準備に失敗した場合、Imports/ に部分ファイルが残ってはならない"
        )
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: importsRoot.path), [])
    }

    func testImportFileStreamsWithoutUsingCopyItem() throws {
        let failingManager = CopyItemForbiddenFileManager()
        let serviceWithFailingManager = AudioImportService(
            importsRoot: importsRoot,
            fileManager: failingManager
        )

        let sourceRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: sourceRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sourceRoot) }

        let sourceURL = sourceRoot.appendingPathComponent("readable.wav")
        let content = Data("streaming fallback content".utf8)
        FileManager.default.createFile(atPath: sourceURL.path, contents: content)

        let importedURL = try serviceWithFailingManager.importFile(from: sourceURL)

        let importedData = try Data(contentsOf: importedURL)
        XCTAssertEqual(importedData, content)
        XCTAssertTrue(FileManager.default.fileExists(atPath: importedURL.path))
    }

    func testCleanupExpiredImportsRemovesOldFilesAndKeepsRecentOnes() throws {
        try FileManager.default.createDirectory(at: importsRoot, withIntermediateDirectories: true)

        let oldURL = importsRoot.appendingPathComponent("old.m4a")
        let recentURL = importsRoot.appendingPathComponent("recent.m4a")
        FileManager.default.createFile(atPath: oldURL.path, contents: Data("old".utf8))
        FileManager.default.createFile(atPath: recentURL.path, contents: Data("recent".utf8))

        let oldDate = Date(timeIntervalSinceNow: -40 * 24 * 60 * 60)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: oldURL.path)

        try service.cleanupExpiredImports(maxAge: 30 * 24 * 60 * 60, now: Date())

        XCTAssertFalse(FileManager.default.fileExists(atPath: oldURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: recentURL.path))
    }

    func testCleanupExpiredImportsIsNoOpWhenImportsRootMissing() throws {
        XCTAssertFalse(FileManager.default.fileExists(atPath: importsRoot.path), "前提: importsRoot が存在しない")

        // importsRoot が存在しない場合でも throw せず、ディレクトリも作成しない
        XCTAssertNoThrow(try service.cleanupExpiredImports())

        XCTAssertFalse(FileManager.default.fileExists(atPath: importsRoot.path), "no-op の cleanup で importsRoot を作成しない")
    }

    func testCleanupExpiredImportsRemovesHiddenTemporaryFile() throws {
        try FileManager.default.createDirectory(at: importsRoot, withIntermediateDirectories: true)
        let hiddenTmpURL = importsRoot.appendingPathComponent(".audio.m4a.tmp-UUID")
        FileManager.default.createFile(atPath: hiddenTmpURL.path, contents: Data("tmp".utf8))

        let oldDate = Date(timeIntervalSinceNow: -40 * 24 * 60 * 60)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: hiddenTmpURL.path)

        try service.cleanupExpiredImports(maxAge: 30 * 24 * 60 * 60, now: Date())

        XCTAssertFalse(FileManager.default.fileExists(atPath: hiddenTmpURL.path))
    }

    func testImportedOldSourceIsNotImmediatelyExpired() throws {
        let sourceRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: sourceRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sourceRoot) }

        let sourceURL = sourceRoot.appendingPathComponent("old-recording.wav")
        FileManager.default.createFile(atPath: sourceURL.path, contents: Data("audio".utf8))
        let oldDate = Date(timeIntervalSinceNow: -40 * 24 * 60 * 60)
        try FileManager.default.setAttributes([.modificationDate: oldDate], ofItemAtPath: sourceURL.path)

        let importedURL = try service.importFile(from: sourceURL)
        try service.cleanupExpiredImports(maxAge: 30 * 24 * 60 * 60, now: Date())

        XCTAssertTrue(FileManager.default.fileExists(atPath: importedURL.path))
    }
}
