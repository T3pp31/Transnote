import Combine
import XCTest

@testable import LocalTranscriber

extension HistorySearchViewModelTests {
    func testSearchAndClearPreserveHistoryStoreBehavior() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let reads = HistorySearchReadRecorder()
        let store = HistoryStore(
            historyRoot: root,
            searchDataLoader: { url in
                XCTAssertFalse(Thread.isMainThread)
                return try reads.load(url)
            }
        )
        let byName = Transcript(
            sourceFileName: "Meeting.wav",
            createdAt: Date(timeIntervalSince1970: 1_700_000_002),
            fullText: "こんにちは"
        )
        let byText = Transcript(
            sourceFileName: "notes.wav",
            createdAt: Date(timeIntervalSince1970: 1_700_000_001),
            fullText: "Meeting notes"
        )
        let other = Transcript(
            sourceFileName: "other.wav",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            fullText: "別の内容"
        )
        for item in [other, byText, byName] {
            try store.save(item)
        }
        try Data("invalid json".utf8).write(to: root.appendingPathComponent("broken.json"))
        let model = HistorySearchViewModel(historyStore: store, waitForDebounce: {})

        await model.search(query: "")
        XCTAssertEqual(model.items.map(\.id), [byName.id, byText.id, other.id])
        await model.search(query: "MEETING")
        XCTAssertEqual(model.items.map(\.id), [byName.id, byText.id])
        XCTAssertEqual(reads.total, 4)
        await model.search(query: "こんにちは")
        XCTAssertEqual(model.items.map(\.id), [byName.id])
        await model.search(query: "no match")
        XCTAssertTrue(model.items.isEmpty)
        await model.search(query: "")
        XCTAssertEqual(model.items.map(\.id), [byName.id, byText.id, other.id])
        await model.search(query: "meeting")
        XCTAssertEqual(model.items.map(\.id), [byName.id, byText.id])
        XCTAssertEqual(reads.total, 4, "The default search closure must retain its store across queries and clears")
    }

    func testHistoryStoreSaveInvalidatesSearchCacheWhenFileMetadataMatches() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let recoveryURL = AppDirectories.tempTranscriptsDirectory.appendingPathComponent("recovery.json")
        let originalRecoveryData = try? Data(contentsOf: recoveryURL)
        defer {
            if let originalRecoveryData {
                try? originalRecoveryData.write(to: recoveryURL, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: recoveryURL)
            }
        }

        let reads = HistorySearchReadRecorder()
        let store = HistoryStore(
            historyRoot: root,
            searchDataLoader: { url in try reads.load(url) }
        )

        var transcript = Transcript(
            sourceFileName: "notes.wav",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            fullText: "alpha"
        )
        let fileURL = root.appendingPathComponent("\(transcript.id.uuidString).json")
        let fixedModificationDate = Date(timeIntervalSince1970: 1_700_000_000)

        try store.save(transcript)
        try FileManager.default.setAttributes(
            [.modificationDate: fixedModificationDate],
            ofItemAtPath: fileURL.path
        )
        let initialAttributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        let initialSize = try XCTUnwrap(initialAttributes[.size] as? NSNumber)
        let initialMtime = try XCTUnwrap(initialAttributes[.modificationDate] as? Date)

        // 初回検索でキャッシュに載せる。
        XCTAssertEqual(store.search(query: "alpha").map(\.id), [transcript.id])
        XCTAssertEqual(reads.total, 1)

        // 同一 ID を同バイト数の別本文で上書きし、更新日時もキャッシュ時と同じ値に揃える。
        transcript.fullText = "bravo"
        try store.save(transcript)
        try FileManager.default.setAttributes(
            [.modificationDate: initialMtime],
            ofItemAtPath: fileURL.path
        )
        let savedAttributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        XCTAssertEqual(savedAttributes[.size] as? NSNumber, initialSize, "同サイズ上書きの前提を満たすこと")
        XCTAssertEqual(savedAttributes[.modificationDate] as? Date, initialMtime, "更新日時一致の前提を満たすこと")

        // メタデータが一致しても save() の明示的 invalidate により再読み込みされ、新本文のみヒットすること。
        XCTAssertTrue(store.search(query: "alpha").isEmpty)
        XCTAssertEqual(store.search(query: "bravo").map(\.id), [transcript.id])
        XCTAssertEqual(reads.total, 2, "save 後の再検索で searchDataLoader が再呼び出しされること")

        // saveWithTemporary 経路でも同様にキャッシュが無効化されること。
        transcript.fullText = "delta"
        try store.saveWithTemporary(transcript)
        try FileManager.default.setAttributes(
            [.modificationDate: initialMtime],
            ofItemAtPath: fileURL.path
        )
        let tempSavedAttributes = try FileManager.default.attributesOfItem(atPath: fileURL.path)
        XCTAssertEqual(tempSavedAttributes[.size] as? NSNumber, initialSize)
        XCTAssertEqual(tempSavedAttributes[.modificationDate] as? Date, initialMtime)

        XCTAssertTrue(store.search(query: "bravo").isEmpty)
        XCTAssertEqual(store.search(query: "delta").map(\.id), [transcript.id])
        XCTAssertEqual(reads.total, 3, "saveWithTemporary 後の再検索でも searchDataLoader が再呼び出しされること")
    }

    func testViewModelQueryChangeAbortsInFlightHistoryStoreScan() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let firstReadStarted = expectation(description: "first scan read started")
        let releaseFirstRead = DispatchSemaphore(value: 0)
        defer { releaseFirstRead.signal() }
        let reads = HistorySearchReadRecorder()
        let gate = CancellationRecorder()

        let store = HistoryStore(
            historyRoot: root,
            searchDataLoader: { url in
                let data = try reads.load(url)
                if gate.value == nil {
                    gate.record(true)
                    firstReadStarted.fulfill()
                    XCTAssertEqual(releaseFirstRead.wait(timeout: .now() + 5), .success)
                }
                return data
            }
        )
        let target = Transcript(
            sourceFileName: "target.wav",
            createdAt: Date(timeIntervalSince1970: 1_700_000_100),
            fullText: "latest-match"
        )
        try store.save(target)
        for index in 0..<4 {
            try store.save(
                Transcript(
                    sourceFileName: "other-\(index).wav",
                    createdAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(index)),
                    fullText: "old-match \(index)"
                )
            )
        }

        let latestCancelledOld = expectation(description: "latest search cancelled previous task")
        let isLatestPhase = CancellationRecorder()
        let model = HistorySearchViewModel(
            historyStore: store,
            waitForDebounce: {
                if isLatestPhase.value == true {
                    latestCancelledOld.fulfill()
                }
            }
        )
        let oldSearch = Task { await model.search(query: "old-match") }
        await fulfillment(of: [firstReadStarted], timeout: 2)

        // 古い走査が 1 件目で停止している間に新しい検索を開始し、cancel() 実行後に解放する。
        isLatestPhase.record(true)
        let latestSearch = Task { await model.search(query: "latest-match") }
        await fulfillment(of: [latestCancelledOld], timeout: 2)
        releaseFirstRead.signal()

        await oldSearch.value
        await latestSearch.value

        XCTAssertEqual(model.items.map(\.id), [target.id])
        // 古い走査は 1 件目で中断し、新しい走査はキャッシュ済み 1 件を再利用して残り 4 件のみ読むため合計 5 回。
        XCTAssertEqual(reads.total, 5)
    }
}
