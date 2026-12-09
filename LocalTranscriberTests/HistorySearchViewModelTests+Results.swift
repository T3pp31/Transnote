import Combine
import XCTest

@testable import LocalTranscriber

extension HistorySearchViewModelTests {
    func testSearchRunsOffMainThreadAndPublishesResults() async {
        let transcript = Transcript(sourceFileName: "meeting.wav", fullText: "hello")
        let model = HistorySearchViewModel(
            searchHistory: { query in
                XCTAssertFalse(Thread.isMainThread)
                XCTAssertEqual(query, "meeting")
                return [transcript]
            },
            waitForDebounce: {}
        )
        let publication = model.$items.dropFirst().sink { items in
            XCTAssertTrue(Thread.isMainThread)
            XCTAssertEqual(items.map(\.id), [transcript.id])
        }
        defer { publication.cancel() }

        await model.search(query: "meeting")

        XCTAssertEqual(model.items.map(\.id), [transcript.id])
    }

    func testCompletedOlderSearchDoesNotClearNewerSearchTaskOwnership() async {
        let firstStarted = expectation(description: "first search started")
        let secondStarted = expectation(description: "second search started")
        let thirdStarted = expectation(description: "third search started")
        let firstRelease = DispatchSemaphore(value: 0)
        let secondRelease = DispatchSemaphore(value: 0)
        defer {
            firstRelease.signal()
            secondRelease.signal()
        }
        let secondCancellation = CancellationRecorder()
        let thirdTranscript = Transcript(sourceFileName: "third.wav")
        let model = HistorySearchViewModel(
            searchHistory: { query in
                switch query {
                case "first":
                    firstStarted.fulfill()
                    XCTAssertEqual(firstRelease.wait(timeout: .now() + 5), .success)
                    return [Transcript(sourceFileName: "first.wav")]
                case "second":
                    secondStarted.fulfill()
                    XCTAssertEqual(secondRelease.wait(timeout: .now() + 5), .success)
                    secondCancellation.record(Task.isCancelled)
                    return [Transcript(sourceFileName: "second.wav")]
                default:
                    thirdStarted.fulfill()
                    return [thirdTranscript]
                }
            },
            waitForDebounce: {}
        )

        let first = Task { await model.search(query: "first") }
        await fulfillment(of: [firstStarted], timeout: 2)

        let second = Task { await model.search(query: "second") }
        await fulfillment(of: [secondStarted], timeout: 2)

        // first が second 実行中に完了しても、second のタスク所有権を消してはならない。
        firstRelease.signal()
        await first.value

        let third = Task { await model.search(query: "third") }
        await fulfillment(of: [thirdStarted], timeout: 2)
        await third.value

        secondRelease.signal()
        await second.value

        XCTAssertEqual(secondCancellation.value, true, "古い検索の完了後も後続タスクをキャンセルできること")
        XCTAssertEqual(model.items.map(\.id), [thirdTranscript.id])
    }

    func testViewModelSearchReflectsOverwrittenTranscriptWithUnchangedMetadata() async throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let reads = HistorySearchReadRecorder()
        let store = HistoryStore(
            historyRoot: root,
            searchDataLoader: { url in try reads.load(url) }
        )
        let model = HistorySearchViewModel(historyStore: store, waitForDebounce: {})

        var transcript = Transcript(
            sourceFileName: "meeting.wav",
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
        let initialSize = try XCTUnwrap(
            try FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber
        )

        await model.search(query: "alpha")
        XCTAssertEqual(model.items.map(\.id), [transcript.id])
        XCTAssertEqual(reads.total, 1)

        transcript.fullText = "bravo"
        try store.save(transcript)
        try FileManager.default.setAttributes(
            [.modificationDate: fixedModificationDate],
            ofItemAtPath: fileURL.path
        )
        XCTAssertEqual(
            try FileManager.default.attributesOfItem(atPath: fileURL.path)[.size] as? NSNumber,
            initialSize
        )

        await model.search(query: "alpha")
        XCTAssertTrue(model.items.isEmpty)
        await model.search(query: "bravo")
        XCTAssertEqual(model.items.map(\.id), [transcript.id])
        XCTAssertEqual(reads.total, 2)
    }

    func testEmptyStateIsHiddenUntilFirstSearchPublishesResults() async {
        let model = HistorySearchViewModel(searchHistory: { _ in [] }, waitForDebounce: {})

        // シート表示直後の初期値の空配列を「履歴なし」と扱わない。
        XCTAssertTrue(model.isSearching)
        XCTAssertFalse(model.showsEmptyState)

        await model.search(query: "")

        XCTAssertFalse(model.isSearching)
        XCTAssertTrue(model.showsEmptyState)
    }

    func testEmptyStateIsHiddenWhileNewQueryIsPendingAfterNoMatches() async {
        let firstStarted = expectation(description: "first debounce started")
        let latestStarted = expectation(description: "latest debounce started")
        let debounce = ManualHistoryDebounce(started: [firstStarted, latestStarted])
        let transcript = Transcript(sourceFileName: "match.wav")
        let model = HistorySearchViewModel(
            searchHistory: { query in query == "match" ? [transcript] : [] },
            waitForDebounce: { await debounce.wait() }
        )

        let noMatch = Task { await model.search(query: "none") }
        await fulfillment(of: [firstStarted], timeout: 2)
        XCTAssertFalse(model.showsEmptyState)
        await debounce.releaseAll()
        await noMatch.value
        XCTAssertTrue(model.showsEmptyState)

        // 0件の結果が残ったまま検索語を変えても、デバウンス待ちの間は「該当なし」を出さない。
        let latest = Task { await model.search(query: "match") }
        await fulfillment(of: [latestStarted], timeout: 2)
        XCTAssertTrue(model.items.isEmpty)
        XCTAssertTrue(model.isSearching)
        XCTAssertFalse(model.showsEmptyState)

        await debounce.releaseAll()
        await latest.value
        XCTAssertFalse(model.isSearching)
        XCTAssertFalse(model.showsEmptyState)
        XCTAssertEqual(model.items.map(\.id), [transcript.id])
    }
}
