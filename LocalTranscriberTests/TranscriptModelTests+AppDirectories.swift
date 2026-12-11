import XCTest

@testable import LocalTranscriber

extension TranscriptModelTests {
    func testAppDirectoriesRootUsesDedicatedDirectoryOnlyWhenUITestRootIsRequested() {
        let baseURL = URL(fileURLWithPath: "/tmp/Application Support", isDirectory: true)

        XCTAssertEqual(
            AppDirectories.applicationSupportRoot(baseURL: baseURL, useUITestDataRoot: false).lastPathComponent,
            "LocalTranscriber"
        )
        XCTAssertEqual(
            AppDirectories.applicationSupportRoot(baseURL: baseURL, useUITestDataRoot: true).lastPathComponent,
            AppDirectories.uiTestDataRootDirectoryName
        )
    }

    func testAppDirectoriesDirectorySizeSumsRegularFiles() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let nested = root.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let first = root.appendingPathComponent("first.bin")
        let second = nested.appendingPathComponent("second.bin")
        XCTAssertTrue(FileManager.default.createFile(atPath: first.path, contents: Data(repeating: 1, count: 12)))
        XCTAssertTrue(FileManager.default.createFile(atPath: second.path, contents: Data(repeating: 2, count: 8)))
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("linked.bin"), withDestinationURL: first
        )

        XCTAssertEqual(try XCTUnwrap(AppDirectories.directorySize(of: root)), 20)
    }

    func testAppDirectoriesDirectorySizeIncludesDotFilesAndHiddenDescendants() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let nested = root.appendingPathComponent("nested", isDirectory: true)
        let hiddenNested = root.appendingPathComponent(".cache/deeper", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: hiddenNested, withIntermediateDirectories: true)

        let files = [
            (root.appendingPathComponent("visible.bin"), 5),
            (root.appendingPathComponent(".hidden.bin"), 7),
            (nested.appendingPathComponent(".hidden.bin"), 11),
            (hiddenNested.appendingPathComponent("payload.bin"), 13),
        ]
        for (url, size) in files {
            try Data(repeating: 1, count: size).write(to: url)
        }

        XCTAssertEqual(try XCTUnwrap(AppDirectories.directorySize(of: root)), 36)
    }

    func testAppDirectoriesDirectorySizeIncludesHiddenAttributeFilesAndDirectories() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let hiddenDirectory = root.appendingPathComponent("cache", isDirectory: true)
        try FileManager.default.createDirectory(at: hiddenDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let hiddenFile = root.appendingPathComponent("hidden.bin")
        try Data(repeating: 1, count: 9).write(to: hiddenFile)
        try Data(repeating: 2, count: 15).write(to: hiddenDirectory.appendingPathComponent("payload.bin"))

        // ドット名ではなく、macOS の隠し属性を持つエントリも集計する。
        var values = URLResourceValues()
        values.isHidden = true
        for var url in [hiddenFile, hiddenDirectory] {
            try url.setResourceValues(values)
            XCTAssertEqual(try url.resourceValues(forKeys: [.isHiddenKey]).isHidden, true)
        }

        XCTAssertEqual(try XCTUnwrap(AppDirectories.directorySize(of: root)), 24)
    }

    func testAppDirectoriesDirectorySizeStopsWhenCancellationIsRequested() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        for index in 0..<8 {
            try Data(repeating: 1, count: 4).write(to: root.appendingPathComponent("\(index).bin"))
        }
        var checkCount = 0

        let size = AppDirectories.directorySize(of: root) {
            checkCount += 1
            return checkCount > 1
        }

        XCTAssertNil(size)
        XCTAssertEqual(checkCount, 2)
    }

    func testAppDirectoriesDirectorySizeReturnsZeroForEmptyAndMissingDirectories() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        XCTAssertEqual(try XCTUnwrap(AppDirectories.directorySize(of: root)), 0)
        XCTAssertEqual(
            try XCTUnwrap(AppDirectories.directorySize(of: root.appendingPathComponent("missing", isDirectory: true))),
            0)
    }

    func testAppDirectoriesClearDirectoryReturnsResultAndPreservesDirectory() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: root.appendingPathComponent("file.bin").path, contents: Data("x".utf8))
        FileManager.default.createFile(atPath: root.appendingPathComponent(".hidden").path, contents: Data("x".utf8))

        XCTAssertTrue(AppDirectories.clearDirectory(root))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path))
        XCTAssertEqual(try XCTUnwrap(AppDirectories.directorySize(of: root)), 0)
        XCTAssertFalse(
            AppDirectories.clearDirectory(
                FileManager.default.temporaryDirectory
                    .appendingPathComponent(UUID().uuidString, isDirectory: true)
            ))

        defer { try? FileManager.default.removeItem(at: root) }
    }

    func testCleanupTransientAudioDataRemovesAudioChunksAndPreservesDirectory() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        XCTAssertTrue(AppDirectories.cleanupTransientAudioData(directory: root))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path))

        let nested = root.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data("audio".utf8).write(to: root.appendingPathComponent("chunk-test-0.m4a"))
        try Data("nested audio".utf8).write(to: nested.appendingPathComponent("chunk-test-1.m4a"))

        XCTAssertTrue(AppDirectories.cleanupTransientAudioData(directory: root))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
    }

    func testCleanupLegacyCheckpointDataRemovesContentsAndDirectory() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try Data("checkpoint text".utf8).write(to: root.appendingPathComponent("\(UUID().uuidString).json"))
        try Data("audio".utf8).write(to: root.appendingPathComponent("chunk-test-0.m4a"))

        XCTAssertTrue(AppDirectories.cleanupLegacyCheckpointData(directory: root))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        XCTAssertTrue(AppDirectories.cleanupLegacyCheckpointData(directory: root))
    }

    func testCleanupTransientAudioDataReturnsFalseWhenDirectoryPathIsFile() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try Data("not a directory".utf8).write(to: root)
        defer { try? FileManager.default.removeItem(at: root) }

        XCTAssertFalse(AppDirectories.cleanupTransientAudioData(directory: root))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path))
    }

    func testTransientAndLegacyCleanupDoNotTraverseRootSymlinks() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let target = root.appendingPathComponent("target", isDirectory: true)
        let transientLink = root.appendingPathComponent("transient", isDirectory: true)
        let legacyLink = root.appendingPathComponent("legacy", isDirectory: true)
        try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }

        let targetFile = target.appendingPathComponent("keep.bin")
        try Data("keep".utf8).write(to: targetFile)
        try fileManager.createSymbolicLink(at: transientLink, withDestinationURL: target)
        try fileManager.createSymbolicLink(at: legacyLink, withDestinationURL: target)

        XCTAssertTrue(AppDirectories.cleanupTransientAudioData(directory: transientLink))
        XCTAssertTrue(AppDirectories.cleanupLegacyCheckpointData(directory: legacyLink))

        XCTAssertTrue(fileManager.fileExists(atPath: targetFile.path))
        XCTAssertTrue(fileManager.fileExists(atPath: transientLink.path))
        XCTAssertFalse(fileManager.fileExists(atPath: legacyLink.path))
        XCTAssertEqual(try fileManager.contentsOfDirectory(atPath: transientLink.path), [])
    }

    func testCleanupTransientAudioDataPropagatesEntryRemovalFailure() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let lockedFile = root.appendingPathComponent("locked.m4a")
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? fileManager.setAttributes([.immutable: false], ofItemAtPath: lockedFile.path)
            try? fileManager.removeItem(at: root)
        }

        try Data("locked".utf8).write(to: lockedFile)
        try fileManager.setAttributes([.immutable: true], ofItemAtPath: lockedFile.path)

        XCTAssertFalse(AppDirectories.cleanupTransientAudioData(directory: root))
        XCTAssertTrue(fileManager.fileExists(atPath: lockedFile.path))
    }

    func testAppDirectoriesClearDirectoryReturnsFalseWhenRemovingEntryFails() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let lockedFile = root.appendingPathComponent("locked.bin")
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            do {
                if fileManager.fileExists(atPath: lockedFile.path) {
                    try fileManager.setAttributes([.immutable: false], ofItemAtPath: lockedFile.path)
                }
                try fileManager.removeItem(at: root)
            } catch {
                XCTFail("一時ディレクトリの後片付けに失敗しました: \(error)")
            }
        }

        let content = Data("locked".utf8)
        try content.write(to: lockedFile)
        // macOS のロック属性で、一覧取得は成功してもエントリの削除だけが失敗する状態を作る。
        try fileManager.setAttributes([.immutable: true], ofItemAtPath: lockedFile.path)
        XCTAssertEqual(try fileManager.contentsOfDirectory(atPath: root.path), ["locked.bin"])
        XCTAssertThrowsError(try fileManager.removeItem(at: lockedFile))

        XCTAssertFalse(AppDirectories.clearDirectory(root))
        XCTAssertTrue(fileManager.fileExists(atPath: root.path))
        XCTAssertEqual(try Data(contentsOf: lockedFile), content)
    }
}
