import XCTest

@testable import LocalTranscriber

extension TranscriptModelTests {
    func testHistoryStoreIsolatesTemporaryRecoveryRoot() throws {
        let historyRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: historyRoot)
            try? FileManager.default.removeItem(at: tempRoot)
        }
        let store = HistoryStore(historyRoot: historyRoot, temporaryRoot: tempRoot)
        let transcript = Transcript(sourceFileName: "isolated.wav", fullText: "recovery content")

        try store.saveWithTemporary(transcript)

        let recoveryFile = tempRoot.appendingPathComponent("recovery.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: recoveryFile.path))
        XCTAssertEqual(store.loadTemporary()?.id, transcript.id)
        XCTAssertEqual(store.loadTemporary()?.fullText, "recovery content")

        store.clearTemporary()
        XCTAssertFalse(FileManager.default.fileExists(atPath: recoveryFile.path))
        XCTAssertNil(store.loadTemporary())
    }

    func testHistoryStoreDelete() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = HistoryStore(historyRoot: root)

        let transcript = Transcript(sourceFileName: "a.wav", fullText: "hello")
        try store.save(transcript)
        store.delete(transcript)

        XCTAssertTrue(store.recent().isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)

    }

    func testSaveTemporaryWritesRecoveryWithoutHistory() throws {
        let historyRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: historyRoot)
            try? FileManager.default.removeItem(at: tempRoot)
        }
        let store = HistoryStore(historyRoot: historyRoot, temporaryRoot: tempRoot)
        let transcript = Transcript(sourceFileName: "recovery-only.wav", fullText: "recovery only")

        try store.saveTemporary(transcript)

        XCTAssertEqual(store.loadTemporary()?.id, transcript.id)
        XCTAssertTrue(store.recent().isEmpty)
        XCTAssertFalse(
            FileManager.default.fileExists(
                atPath: historyRoot.appendingPathComponent("\(transcript.id.uuidString).json").path))
    }

    func testSaveWithTemporaryWritesHistoryAndRecovery() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let recoveryURL = AppDirectories.tempTranscriptsDirectory.appendingPathComponent("recovery.json")
        let recoveryData = try? Data(contentsOf: recoveryURL)
        defer {
            if let recoveryData {
                try? recoveryData.write(to: recoveryURL, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: recoveryURL)
            }
        }

        let transcript = Transcript(sourceFileName: "meeting.wav", fullText: "hello")
        try HistoryStore(historyRoot: root).saveWithTemporary(transcript)

        let saved = try XCTUnwrap(HistoryStore(historyRoot: root).recent(limit: 1).first)
        XCTAssertEqual(saved.id, transcript.id)
        XCTAssertEqual(saved.fullText, transcript.fullText)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let recovered = try decoder.decode(Transcript.self, from: Data(contentsOf: recoveryURL))
        XCTAssertEqual(recovered.id, transcript.id)
        XCTAssertEqual(recovered.fullText, transcript.fullText)
    }
}
