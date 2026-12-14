import Darwin
import XCTest

@testable import LocalTranscriber

extension AudioImportServiceTests {
    func testImportFileCopiesIntoSandboxDirectory() throws {
        let sourceRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: sourceRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sourceRoot) }

        let sourceURL = sourceRoot.appendingPathComponent("sample.wav")
        let content = Data("RIFF".utf8)
        FileManager.default.createFile(atPath: sourceURL.path, contents: content)

        let importedURL = try service.importFile(from: sourceURL)

        XCTAssertTrue(importedURL.path.hasPrefix(importsRoot.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: importedURL.path))
        XCTAssertTrue(FileManager.default.fileExists(atPath: sourceURL.path), "取り込み後も元ファイルを保持する")
        XCTAssertEqual(try Data(contentsOf: sourceURL), content, "元ファイルの内容を変更しない")
        XCTAssertEqual(try Data(contentsOf: importedURL), content, "既定設定のコピーで内容が一致する")
    }

    func testImportFileSkipsCopyWhenAlreadyInImportsDirectory() throws {
        try FileManager.default.createDirectory(at: importsRoot, withIntermediateDirectories: true)
        let importedURL = importsRoot.appendingPathComponent("sample.m4a")
        let content = Data("test".utf8)
        FileManager.default.createFile(atPath: importedURL.path, contents: content)

        let result = try service.importFile(from: importedURL)

        XCTAssertEqual(result.standardizedFileURL, importedURL.standardizedFileURL)
        XCTAssertTrue(FileManager.default.fileExists(atPath: importedURL.path))
        XCTAssertEqual(try Data(contentsOf: importedURL), content)
    }

    func testImportFileSkipsCopyWhenImportsDirectoryIsReachedThroughSymlinkedParent() throws {
        try FileManager.default.createDirectory(at: importsRoot, withIntermediateDirectories: true)
        let importedURL = importsRoot.appendingPathComponent("sample.m4a")
        let content = Data("test".utf8)
        FileManager.default.createFile(atPath: importedURL.path, contents: content)
        let sourceRoot = try makeSourceRoot()
        let linkedImportsRoot = sourceRoot.appendingPathComponent("imports-link", isDirectory: true)
        try FileManager.default.createSymbolicLink(at: linkedImportsRoot, withDestinationURL: importsRoot)
        let aliasedURL = linkedImportsRoot.appendingPathComponent(importedURL.lastPathComponent)

        let result = try service.importFile(from: aliasedURL)

        XCTAssertEqual(result.standardizedFileURL, aliasedURL.standardizedFileURL)
        XCTAssertEqual(
            try FileManager.default.contentsOfDirectory(atPath: importsRoot.path), [importedURL.lastPathComponent])
        XCTAssertEqual(try Data(contentsOf: importedURL), content)
    }

    func testImportFileUsesPreferredFileNameWhenSourceNameIsPlaceholder() throws {
        let sourceRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: sourceRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sourceRoot) }

        let sourceURL = sourceRoot.appendingPathComponent("file URL")
        FileManager.default.createFile(atPath: sourceURL.path, contents: Data("fake audio".utf8))

        let importedURL = try service.importFile(from: sourceURL, preferredFileName: "recording.m4a")

        XCTAssertEqual(importedURL.pathExtension.lowercased(), "m4a")
        XCTAssertEqual(importedURL.lastPathComponent, "recording.m4a")
        XCTAssertTrue(FileManager.default.fileExists(atPath: importedURL.path))
    }

    func testImportFileInfersM4AExtensionFromContentTypeForPlaceholderName() throws {
        let sourceRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: sourceRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sourceRoot) }

        let sourceURL = sourceRoot.appendingPathComponent("CFNetworkDownload_tmp")
        let m4aHeader = Data([
            0x00, 0x00, 0x00, 0x1c, 0x66, 0x74, 0x79, 0x70,
            0x4d, 0x34, 0x41, 0x20, 0x00, 0x00, 0x00, 0x00,
            0x6d, 0x70, 0x34, 0x32, 0x69, 0x73, 0x6f, 0x6d,
        ])
        FileManager.default.createFile(atPath: sourceURL.path, contents: m4aHeader)

        let importedURL = try service.importFile(from: sourceURL)

        XCTAssertEqual(importedURL.pathExtension.lowercased(), "m4a")
        XCTAssertTrue(importedURL.lastPathComponent.hasPrefix("imported-audio"))
    }

    func testImportFileCopiesGrowingSourceExactlyAtLimitAcrossMultipleBuffers() throws {
        let sourceURL = try makeSourceRoot().appendingPathComponent("growing.wav")
        try Data("audio".utf8).write(to: sourceURL)
        let bufferSize = 1024
        let content = Data((0..<(bufferSize * 2 + 17)).map { UInt8($0 % 251) })
        let growingManager = GrowingSourceFileManager(sourceURL: sourceURL, grownContent: content)
        let limitedService = AudioImportService(
            importsRoot: importsRoot,
            fileManager: growingManager,
            maxImportFileSizeBytes: Int64(content.count),
            copyBufferSize: bufferSize
        )

        let importedURL = try limitedService.importFile(from: sourceURL)

        XCTAssertEqual(try Data(contentsOf: importedURL), content)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: importsRoot.path), ["growing.wav"])
        XCTAssertTrue(growingManager.removedTemporaryFileSizes.isEmpty)
    }

    func testImportFileResendsRemainingBytesAfterPartialWrites() throws {
        let sourceURL = try makeSourceRoot().appendingPathComponent("partial.wav")
        let bufferSize = 64
        let content = Data((0..<(bufferSize * 3 + 5)).map { UInt8($0 % 251) })
        try content.write(to: sourceURL)
        let recorder = PartialWriteOutputStreamRecorder(maxBytesPerWrite: 7)
        let partialWriteService = AudioImportService(
            importsRoot: importsRoot,
            copyBufferSize: bufferSize,
            makeOutputStream: { recorder.makeStream(url: $0) }
        )

        let importedURL = try partialWriteService.importFile(from: sourceURL)

        XCTAssertEqual(try Data(contentsOf: importedURL), content, "部分書き込み後も残りが再送され全バイトが保存される")
        let calls = recorder.writeCalls
        XCTAssertTrue(calls.contains { $0.written < $0.requested }, "テスト用ストリームで部分書き込みが発生していること")
        XCTAssertEqual(calls.reduce(0) { $0 + $1.written }, content.count)
        for (previous, current) in zip(calls, calls.dropFirst()) where previous.written < previous.requested {
            XCTAssertEqual(current.requested, previous.requested - previous.written, "未書き込みの残りだけを再送する")
        }
    }

    func testValidateAcceptsExtensionFromPreferredFileName() throws {
        let sourceRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: sourceRoot, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: sourceRoot) }

        let sourceURL = sourceRoot.appendingPathComponent("PasteboardTemp")
        FileManager.default.createFile(atPath: sourceURL.path, contents: Data("not-audio".utf8))

        let audioFileService = AudioFileService()
        let info = try audioFileService.validate(url: sourceURL, preferredFileName: "memo.m4a")

        XCTAssertEqual(info.fileExtension, "m4a")
        XCTAssertEqual(info.fileName, "PasteboardTemp")
    }
}
