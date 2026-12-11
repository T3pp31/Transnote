import Darwin
import XCTest

@testable import LocalTranscriber

extension AudioImportServiceTests {
    func testImportFileThrowsWhenFileExceedsSizeLimit() throws {
        let limitedService = AudioImportService(importsRoot: importsRoot, maxImportFileSizeBytes: 10)

        let sourceRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: sourceRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sourceRoot) }

        let sourceURL = sourceRoot.appendingPathComponent("large.wav")
        FileManager.default.createFile(atPath: sourceURL.path, contents: Data(repeating: 0, count: 11))

        XCTAssertThrowsError(try limitedService.importFile(from: sourceURL)) { error in
            guard case AppError.fileTooLarge = error else {
                XCTFail("Expected fileTooLarge, got \(error)")
                return
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: importsRoot.appendingPathComponent("large.wav").path))
    }

    func testImportFileSucceedsWhenFileWithinSizeLimit() throws {
        let limitedService = AudioImportService(importsRoot: importsRoot, maxImportFileSizeBytes: 10)

        let sourceRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: sourceRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sourceRoot) }

        let sourceURL = sourceRoot.appendingPathComponent("small.wav")
        FileManager.default.createFile(atPath: sourceURL.path, contents: Data(repeating: 0, count: 10))

        let importedURL = try limitedService.importFile(from: sourceURL)

        XCTAssertTrue(importedURL.path.hasPrefix(importsRoot.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: importedURL.path))
        XCTAssertEqual(try Data(contentsOf: importedURL), Data(repeating: 0, count: 10))
    }

    func testImportFileRejectsDirectoryWithSupportedExtension() throws {
        let sourceRoot = try makeSourceRoot()
        let directoryURL = sourceRoot.appendingPathComponent("evil.mp3", isDirectory: true)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)
        let childURL = directoryURL.appendingPathComponent("large.dat")
        try Data(repeating: 0, count: 1024).write(to: childURL)

        XCTAssertThrowsError(try service.importFile(from: directoryURL)) { error in
            guard case AppError.fileAccessDenied = error else {
                return XCTFail("Expected fileAccessDenied, got \(error)")
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: importsRoot.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: childURL.path))
    }

    func testImportFileRejectsFIFOWithoutOpeningIt() throws {
        let sourceRoot = try makeSourceRoot()
        let fifoURL = sourceRoot.appendingPathComponent("pipe.wav")
        try fifoURL.withUnsafeFileSystemRepresentation { path in
            let path = try XCTUnwrap(path)
            XCTAssertEqual(mkfifo(path, 0o600), 0)
        }

        // 検証ガードが退行しても FIFO の open でテストが停止しないよう、
        // 実際の FIFO 属性を取得した直後にテスト用の通常ファイルへ置き換える。
        let fifoService = AudioImportService(importsRoot: importsRoot, fileManager: FIFOAttributesFileManager())
        XCTAssertThrowsError(try fifoService.importFile(from: fifoURL)) { error in
            guard case AppError.fileAccessDenied = error else {
                return XCTFail("Expected fileAccessDenied, got \(error)")
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: importsRoot.path))
    }

    func testImportFileRejectsDirectoryAlreadyInsideImports() throws {
        let directoryURL = importsRoot.appendingPathComponent("evil.mp3", isDirectory: true)
        try FileManager.default.createDirectory(at: directoryURL, withIntermediateDirectories: true)

        XCTAssertThrowsError(try service.importFile(from: directoryURL)) { error in
            guard case AppError.fileAccessDenied = error else {
                return XCTFail("Expected fileAccessDenied, got \(error)")
            }
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: importsRoot.path), ["evil.mp3"])
    }

    func testImportFileRejectsMissingSizeAttribute() throws {
        let sourceURL = try makeSourceRoot().appendingPathComponent("sample.wav")
        try Data("audio".utf8).write(to: sourceURL)
        let missingSizeService = AudioImportService(importsRoot: importsRoot, fileManager: MissingSizeFileManager())

        XCTAssertThrowsError(try missingSizeService.importFile(from: sourceURL)) { error in
            guard case AppError.fileAccessDenied = error else {
                return XCTFail("Expected fileAccessDenied, got \(error)")
            }
        }
        XCTAssertFalse(FileManager.default.fileExists(atPath: importsRoot.path))
    }

    func testImportFileRejectsOnFirstReadWhenBufferExceedsLimitAndSourceGrows() throws {
        let sourceURL = try makeSourceRoot().appendingPathComponent("growing-large-buffer.wav")
        try Data("audio".utf8).write(to: sourceURL)
        // バッファサイズが上限より大きい場合でも初回読み込みで上限超過を検出し、作成済みなら 0 バイト一時ファイルを片付ける。
        let bufferSize = 4096
        let limit = 1024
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
        XCTAssertTrue(
            growingManager.removedTemporaryFileSizes.isEmpty
                || growingManager.removedTemporaryFileSizes == [0],
            "一時ファイルを生成した場合は 0 バイトのうちに削除すること"
        )
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: importsRoot.path), [])
        XCTAssertEqual(try Data(contentsOf: sourceURL), grownContent, "ソースは削除・切り詰めしない")
    }
}
