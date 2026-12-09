import XCTest

@testable import LocalTranscriber

extension TranscriptModelTests {
    func testHistoryStoreSearchLimitsByCreationDateInsteadOfModificationDate() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = HistoryStore(historyRoot: root)
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let older = Transcript(sourceFileName: "older.wav", createdAt: baseDate, fullText: "needle")
        let middle = Transcript(
            sourceFileName: "middle.wav", createdAt: baseDate.addingTimeInterval(100), fullText: "needle"
        )
        let newest = Transcript(
            sourceFileName: "newest.wav", createdAt: baseDate.addingTimeInterval(200), fullText: "needle"
        )

        // 古い履歴の再保存を模し、作成日時と逆順の更新日時を明示して走査順を固定する。
        for (transcript, offset) in [(older, 600.0), (middle, 500.0), (newest, 400.0)] {
            try store.save(transcript)
            try FileManager.default.setAttributes(
                [.modificationDate: baseDate.addingTimeInterval(offset)],
                ofItemAtPath: root.appendingPathComponent("\(transcript.id.uuidString).json").path
            )
        }

        XCTAssertEqual(store.search(query: "needle", limit: 1).map(\.id), [newest.id])
        XCTAssertEqual(store.search(query: "needle", limit: 2).map(\.id), [newest.id, middle.id])
        XCTAssertEqual(store.search(query: "needle", limit: 10).map(\.id), [newest.id, middle.id, older.id])
        XCTAssertEqual(store.search(query: "needle", limit: 2).map(\.id), store.recent(limit: 2).map(\.id))
    }

    func testHistoryStoreSearchMatchesTextAndFileNameAndSkipsInvalidJSON() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = HistoryStore(historyRoot: root)
        XCTAssertTrue(store.search(query: "needle").isEmpty)

        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let textMatch = Transcript(sourceFileName: "meeting.wav", createdAt: baseDate, fullText: "A Needle appears")
        let fileNameMatch = Transcript(
            sourceFileName: "NEEDLE-recording.wav", createdAt: baseDate.addingTimeInterval(100), fullText: "other text"
        )
        let nonMatch = Transcript(
            sourceFileName: "unrelated.wav", createdAt: baseDate.addingTimeInterval(200), fullText: "other text"
        )
        for transcript in [textMatch, fileNameMatch, nonMatch] {
            try store.save(transcript)
        }
        try Data("not valid JSON".utf8).write(to: root.appendingPathComponent("broken.json"))

        XCTAssertEqual(store.search(query: "nEeDlE", limit: 10).map(\.id), [fileNameMatch.id, textMatch.id])
        XCTAssertEqual(store.search(query: "nEeDlE", limit: 1).map(\.id), [fileNameMatch.id])
        XCTAssertTrue(store.search(query: "absent").isEmpty)
        XCTAssertTrue(store.search(query: "needle", limit: 0).isEmpty)
        XCTAssertEqual(store.search(query: "", limit: 2).map(\.id), [nonMatch.id, fileNameMatch.id])
    }

    func testHistoryStoreSearchCachesUnchangedTranscriptsAndInvalidJSON() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = HistoryStore(historyRoot: root)
        let reads = HistorySearchReadRecorder()
        let store = HistoryStore(historyRoot: root, searchDataLoader: { try reads.load($0) })
        let older = Transcript(
            sourceFileName: "notes.wav", createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            fullText: String(repeating: "長い本文 ÄRGER Needle ", count: 1000)
        )
        let newer = Transcript(
            sourceFileName: "NEEDLE.wav", createdAt: older.createdAt.addingTimeInterval(100), fullText: "other text"
        )
        try writer.save(older)
        try writer.save(newer)
        try Data("broken JSON".utf8).write(to: root.appendingPathComponent("broken.json"))

        XCTAssertEqual(store.search(query: "needle", limit: 1).map(\.id), [newer.id])
        XCTAssertEqual(reads.total, 3)
        // limit が小さくても全候補を索引化し、別の検索語・件数でも再利用する。
        let copy = store
        XCTAssertEqual(copy.search(query: "NEEDLE", limit: 10).map(\.id), [newer.id, older.id])
        XCTAssertEqual(store.search(query: "ärger").map(\.id), [older.id])
        XCTAssertTrue(store.search(query: "absent").isEmpty)
        XCTAssertTrue(store.search(query: "needle", limit: 0).isEmpty)
        XCTAssertTrue(store.search(query: "needle", limit: -1).isEmpty)
        XCTAssertEqual(reads.total, 3, "Unchanged valid and invalid JSON must not be read or decoded again")
    }

    func testHistoryStoreSearchRefreshesExternalChangesAndPrunesDeletedFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = HistoryStore(historyRoot: root)
        let reads = HistorySearchReadRecorder()
        let store = HistoryStore(historyRoot: root, searchDataLoader: { try reads.load($0) })
        var transcript = Transcript(sourceFileName: "notes.wav", fullText: "alpha")
        let unchanged = Transcript(sourceFileName: "unchanged.wav", fullText: "needle")
        let url = root.appendingPathComponent("\(transcript.id.uuidString).json")
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        func setModificationDate(_ offset: TimeInterval) throws {
            try FileManager.default.setAttributes(
                [.modificationDate: baseDate.addingTimeInterval(offset)], ofItemAtPath: url.path
            )
        }
        try writer.save(transcript)
        try writer.save(unchanged)
        try setModificationDate(0)
        XCTAssertEqual(store.search(query: "alpha").map(\.id), [transcript.id])
        XCTAssertEqual(reads.total, 2)

        // 同じサイズで更新日時だけが変わったファイルも再読み込みする。
        transcript.fullText = "bravo"
        try writer.save(transcript)
        try setModificationDate(10)
        XCTAssertTrue(store.search(query: "alpha").isEmpty)
        XCTAssertEqual(store.search(query: "bravo").first?.fullText, "bravo")
        XCTAssertEqual(reads.total, 3)

        // 更新日時を維持したままサイズが変わった場合も無効化する。
        transcript.fullText = "a much longer replacement"
        try writer.save(transcript)
        try setModificationDate(10)
        XCTAssertEqual(store.search(query: "replacement").map(\.id), [transcript.id])
        XCTAssertEqual(reads.total, 4)

        let added = Transcript(sourceFileName: "ADDED.wav", fullText: "new entry")
        try writer.save(added)
        XCTAssertEqual(store.search(query: "added").map(\.id), [added.id])
        XCTAssertEqual(reads.total, 5)

        try Data("invalid JSON".utf8).write(to: url, options: .atomic)
        try setModificationDate(20)
        XCTAssertTrue(store.search(query: "replacement").isEmpty)
        XCTAssertTrue(store.search(query: "replacement").isEmpty)
        XCTAssertEqual(reads.total, 6)
        try writer.save(transcript)
        try setModificationDate(30)
        XCTAssertEqual(store.search(query: "replacement").map(\.id), [transcript.id])
        XCTAssertEqual(reads.total, 7)

        try FileManager.default.removeItem(at: url)
        XCTAssertTrue(store.search(query: "replacement").isEmpty)
        XCTAssertEqual(reads.total, 7)
        // 同じパス・メタデータで復活しても、削除済みエントリを使い回さない。
        try writer.save(transcript)
        try setModificationDate(30)
        XCTAssertEqual(store.search(query: "replacement").map(\.id), [transcript.id])
        XCTAssertEqual(reads.total, 8)
        XCTAssertEqual(reads.count(for: root.appendingPathComponent("\(unchanged.id.uuidString).json")), 1)

        try FileManager.default.removeItem(at: root)
        XCTAssertTrue(store.search(query: "needle").isEmpty)
        try writer.save(unchanged)
        XCTAssertEqual(store.search(query: "needle").map(\.id), [unchanged.id])
        XCTAssertEqual(reads.total, 9)
    }

    func testHistoryStoreSearchInvalidatesOwnSavesAndDeletesWithUnchangedMetadata() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // 同じディレクトリでも基準 URL や ./ の有無が違う表現を明示的に使う。
        let relativeRoot = try XCTUnwrap(URL(string: "./", relativeTo: root))
        XCTAssertEqual(relativeRoot.standardizedFileURL.path, root.standardizedFileURL.path)
        let reads = HistorySearchReadRecorder()
        let store = HistoryStore(historyRoot: relativeRoot, searchDataLoader: { try reads.load($0) })
        var transcript = Transcript(sourceFileName: "notes.wav", fullText: "alpha")
        let url = root.appendingPathComponent("\(transcript.id.uuidString).json")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        func restoreModificationDate() throws {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        try store.save(transcript)
        try restoreModificationDate()
        XCTAssertEqual(store.search(query: "alpha").map(\.id), [transcript.id])
        XCTAssertEqual(reads.total, 1)

        transcript.fullText = "bravo"
        try store.save(transcript)
        try restoreModificationDate()
        XCTAssertTrue(store.search(query: "alpha").isEmpty)
        XCTAssertEqual(store.search(query: "bravo").map(\.id), [transcript.id])
        XCTAssertEqual(reads.total, 2)

        store.delete(transcript)
        // 次の検索より前に別ストアが同サイズで再作成しても、delete 前の本文は返さない。
        transcript.fullText = "alpha"
        try HistoryStore(historyRoot: root).save(transcript)
        try restoreModificationDate()
        XCTAssertTrue(store.search(query: "bravo").isEmpty)
        XCTAssertEqual(store.search(query: "alpha").map(\.id), [transcript.id])
        XCTAssertEqual(reads.total, 3)
    }

    func testHistoryStoreSearchRetriesReadFailuresAndSerializesConcurrentCacheAccess() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let transcript = Transcript(sourceFileName: "meeting.wav", fullText: "needle")
        try HistoryStore(historyRoot: root).save(transcript)
        let reads = HistorySearchReadRecorder()
        let store = HistoryStore(
            historyRoot: root,
            searchDataLoader: { url in
                let data = try reads.load(url)
                if reads.count(for: url) == 1 { throw CocoaError(.fileReadNoPermission) }
                return data
            }
        )
        XCTAssertTrue(store.search(query: "needle", limit: 0).isEmpty)
        XCTAssertEqual(reads.total, 0)
        XCTAssertTrue(store.search(query: "needle").isEmpty)
        XCTAssertEqual(reads.total, 1)

        DispatchQueue.concurrentPerform(iterations: 20) { index in
            let query = index.isMultiple(of: 2) ? "NEEDLE" : "MEETING"
            XCTAssertEqual(store.search(query: query).map(\.id), [transcript.id])
        }
        XCTAssertEqual(reads.total, 2, "A read failure must be retried, then concurrent searches must share the cache")
    }

    func testHistoryStoreSearchCacheEnforcesEntryAndByteLimits() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = HistoryStore(historyRoot: root)
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        for index in 0..<5 {
            let transcript = Transcript(
                sourceFileName: "item-\(index).wav",
                createdAt: baseDate.addingTimeInterval(Double(index)),
                fullText: "keyword-\(index) " + String(repeating: "a", count: 200)
            )
            try writer.save(transcript)
        }

        // 件数上限 2 のキャッシュでは、5 件走査してもキャッシュ保持件数が 2 以下に収まる。
        let entryBoundedStore = HistoryStore(
            historyRoot: root,
            maxSearchCacheEntries: 2,
            maxSearchCacheBytes: 1024 * 1024
        )
        let matches = entryBoundedStore.search(query: "keyword", limit: 10)
        XCTAssertEqual(matches.count, 5, "キャッシュ上限より多い履歴でも検索結果は全件返すこと")
        XCTAssertLessThanOrEqual(entryBoundedStore.searchCacheEntryCountForTesting, 2)

        // バイト上限を超えるエントリはキャッシュに常駐させない（結果自体は返す）。
        let byteBoundedStore = HistoryStore(
            historyRoot: root,
            maxSearchCacheEntries: 50,
            maxSearchCacheBytes: 100
        )
        XCTAssertEqual(byteBoundedStore.search(query: "keyword-0", limit: 10).count, 1)
        XCTAssertLessThanOrEqual(byteBoundedStore.searchCacheBytesForTesting, 100)
        XCTAssertEqual(byteBoundedStore.searchCacheEntryCountForTesting, 0)
    }

    func testHistoryStoreSearchLoadsFullTranscriptOnlyForReturnedMatches() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = HistoryStore(historyRoot: root)
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        let transcripts = (0..<10).map { index in
            Transcript(
                sourceFileName: "doc-\(index).wav",
                createdAt: baseDate.addingTimeInterval(Double(index)),
                fullText: index < 6 ? "shared-needle \(index)" : "unrelated \(index)",
                segments: [TranscriptSegment(startTime: 0, endTime: 1, text: "seg-\(index)")]
            )
        }
        for item in transcripts {
            try writer.save(item)
        }

        let fullReads = HistoryTranscriptReadProbe()
        let store = HistoryStore(
            historyRoot: root,
            readTranscriptData: { try fullReads.read($0) }
        )

        let results = store.search(query: "shared-needle", limit: 2)
        XCTAssertEqual(results.map(\.id), [transcripts[5].id, transcripts[4].id])
        XCTAssertEqual(results.first?.segments.first?.text, "seg-5")
        XCTAssertEqual(fullReads.urls.count, 2, "不一致や limit 外の履歴は完全デコードしないこと")
    }
}
