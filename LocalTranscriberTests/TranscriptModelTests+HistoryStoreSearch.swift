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

    // MARK: - 検索のロック区間とキャッシュ整合性 (#1036)

    func testHistoryStoreSaveDeleteAndRecentDoNotWaitForInFlightSearchRead() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        var transcript = Transcript(sourceFileName: "notes.wav", fullText: "needle")
        let url = historyURL(for: transcript, in: root)
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        func restoreModificationDate() throws {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        try HistoryStore(historyRoot: root).save(transcript)
        try restoreModificationDate()
        let initialSize = try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber

        let readStarted = DispatchSemaphore(value: 0)
        let releaseRead = DispatchSemaphore(value: 0)
        let reads = HistorySearchReadRecorder()
        let store = HistoryStore(
            historyRoot: root,
            searchDataLoader: { url in
                let data = try reads.load(url)
                // 保存前の本文を読んだ直後で、最初の検索を停止させる。
                if reads.total == 1 {
                    readStarted.signal()
                    XCTAssertEqual(releaseRead.wait(timeout: .now() + 10), .success)
                }
                return data
            }
        )
        let searchFinished = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            _ = store.search(query: "needle")
            searchFinished.signal()
        }
        XCTAssertEqual(readStarted.wait(timeout: .now() + 5), .success)

        // 検索がファイルを読み込み中でも、保存・削除・一覧は検索の完了を待たない。
        transcript.fullText = "edited"
        try store.save(transcript)
        try restoreModificationDate()
        XCTAssertEqual(
            try FileManager.default.attributesOfItem(atPath: url.path)[.size] as? NSNumber, initialSize,
            "同サイズ・同更新日時の上書きという前提を満たすこと"
        )
        let other = Transcript(sourceFileName: "other.wav", fullText: "other")
        try store.save(other)
        store.delete(other)
        XCTAssertEqual(store.recent(limit: 10).map(\.fullText), ["edited"])
        XCTAssertEqual(searchFinished.wait(timeout: .now()), .timedOut, "最初の検索はまだ読み込み中であること")

        releaseRead.signal()
        XCTAssertEqual(searchFinished.wait(timeout: .now() + 5), .success)
        // 保存前に読んだ本文は、更新日時・サイズが一致していてもキャッシュへ書き戻さない。
        XCTAssertTrue(store.search(query: "needle").isEmpty)
        XCTAssertEqual(store.search(query: "edited").map(\.id), [transcript.id])
        XCTAssertEqual(reads.total, 2)
    }

    func testHistoryStoreConcurrentSearchKeepsNewerEntriesAndDropsReadsOfDeletedFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = HistoryStore(historyRoot: root)
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let kept = Transcript(sourceFileName: "kept.wav", createdAt: baseDate, fullText: "needle kept")
        let deleted = Transcript(
            sourceFileName: "deleted.wav", createdAt: baseDate.addingTimeInterval(100), fullText: "needle deleted"
        )
        // 最初の検索が kept より先に deleted を読むよう、更新日時の順序を固定する。
        for (transcript, offset) in [(kept, 0.0), (deleted, 100.0)] {
            try writer.save(transcript)
            try FileManager.default.setAttributes(
                [.modificationDate: baseDate.addingTimeInterval(offset)],
                ofItemAtPath: historyURL(for: transcript, in: root).path
            )
        }
        let deletedPath = historyFilePath(historyURL(for: deleted, in: root))

        let readStarted = DispatchSemaphore(value: 0)
        let releaseRead = DispatchSemaphore(value: 0)
        let reads = HistorySearchReadRecorder()
        let store = HistoryStore(
            historyRoot: root,
            searchDataLoader: { url in
                let data = try reads.load(url)
                if historyFilePath(url) == deletedPath, reads.count(for: url) == 1 {
                    readStarted.signal()
                    XCTAssertEqual(releaseRead.wait(timeout: .now() + 10), .success)
                }
                return data
            }
        )
        let firstSearchReturnedKept = CancellationRecorder()
        let firstSearchFinished = DispatchSemaphore(value: 0)
        DispatchQueue.global().async {
            firstSearchReturnedKept.record(store.search(query: "needle").map(\.id) == [kept.id])
            firstSearchFinished.signal()
        }
        XCTAssertEqual(readStarted.wait(timeout: .now() + 5), .success)

        // 最初の検索が削除予定ファイルを読み込み中に、削除・追加と別の検索を完了できる。
        store.delete(deleted)
        let added = Transcript(
            sourceFileName: "added.wav", createdAt: baseDate.addingTimeInterval(200), fullText: "needle added"
        )
        try store.save(added)
        XCTAssertEqual(store.search(query: "needle").map(\.id), [added.id, kept.id])
        XCTAssertEqual(store.searchCacheEntryCountForTesting, 2)
        XCTAssertEqual(firstSearchFinished.wait(timeout: .now()), .timedOut, "最初の検索はまだ読み込み中であること")

        releaseRead.signal()
        XCTAssertEqual(firstSearchFinished.wait(timeout: .now() + 5), .success)
        XCTAssertEqual(firstSearchReturnedKept.value, true)
        // 先に始まった検索の prune は走査開始後に登録された added を消さず、削除済みファイルの読み込み結果も登録しない。
        XCTAssertEqual(store.searchCacheEntryCountForTesting, 2)
        XCTAssertEqual(store.search(query: "needle").map(\.id), [added.id, kept.id])
        XCTAssertEqual(reads.total, 3, "後から始まった検索の索引を再読み込みしないこと")
    }

    func testHistoryStoreConcurrentSearchesAndSavesConvergeToLatestContent() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = HistoryStore(historyRoot: root)
        let fixedDate = Date(timeIntervalSince1970: 1_700_000_000)
        let writerCount = 4
        let revisions = 11...29
        let transcripts = (0..<writerCount).map {
            Transcript(sourceFileName: "doc-\($0).wav", fullText: "t\($0)-rev10")
        }
        let urls = transcripts.map { historyURL(for: $0, in: root) }
        for (transcript, url) in zip(transcripts, urls) {
            try store.save(transcript)
            try FileManager.default.setAttributes([.modificationDate: fixedDate], ofItemAtPath: url.path)
        }

        // 書き込み側は同じサイズ・同じ更新日時で上書きし、保存時の無効化だけで古い本文を見分けさせる。
        DispatchQueue.concurrentPerform(iterations: writerCount * 2) { worker in
            if worker < writerCount {
                var transcript = transcripts[worker]
                for revision in revisions {
                    transcript.fullText = "t\(worker)-rev\(revision)"
                    do {
                        try store.save(transcript)
                        try FileManager.default.setAttributes(
                            [.modificationDate: fixedDate], ofItemAtPath: urls[worker].path
                        )
                    } catch {
                        XCTFail("保存に失敗しないこと: \(error)")
                    }
                }
            } else {
                for revision in revisions {
                    _ = store.search(query: "rev")
                    _ = store.search(query: "t\(revision % writerCount)-rev")
                    _ = store.recent(limit: 2)
                }
            }
        }

        for (index, transcript) in transcripts.enumerated() {
            XCTAssertEqual(store.search(query: "t\(index)-rev\(revisions.upperBound)").map(\.id), [transcript.id])
            XCTAssertTrue(store.search(query: "t\(index)-rev\(revisions.upperBound - 1)").isEmpty)
        }
        XCTAssertEqual(store.search(query: "rev", limit: 10).count, writerCount)
        XCTAssertLessThanOrEqual(store.searchCacheEntryCountForTesting, writerCount)
    }
}
