import Combine
import XCTest

@testable import LocalTranscriber

extension HistorySearchViewModelTests {
    func testCanceledInputDuringDebounceDoesNotSearch() async {
        let firstStarted = expectation(description: "first debounce started")
        let latestStarted = expectation(description: "latest debounce started")
        let searched = expectation(description: "only the latest input is searched")
        searched.assertForOverFulfill = true
        let debounce = ManualHistoryDebounce(started: [firstStarted, latestStarted])
        let transcript = Transcript(sourceFileName: "latest.wav")
        let model = HistorySearchViewModel(
            searchHistory: { query in
                XCTAssertEqual(query, "latest")
                searched.fulfill()
                return [transcript]
            },
            waitForDebounce: { await debounce.wait() }
        )

        let first = Task { await model.search(query: "l") }
        await fulfillment(of: [firstStarted], timeout: 2)
        first.cancel()
        let latest = Task { await model.search(query: "latest") }
        await fulfillment(of: [latestStarted], timeout: 2)
        XCTAssertTrue(model.items.isEmpty)

        // キャンセルを無視する待機でも、古い入力では I/O を開始しない。
        await debounce.releaseAll()
        await first.value
        await latest.value
        await fulfillment(of: [searched], timeout: 2)
        XCTAssertEqual(model.items.map(\.id), [transcript.id])
    }

    func testCancellationErrorDuringDebounceDoesNotSearch() async {
        let model = HistorySearchViewModel(
            searchHistory: { _ in
                XCTFail("Canceled debounce must not start history I/O")
                return []
            },
            waitForDebounce: { throw CancellationError() }
        )

        await model.search(query: "canceled")

        XCTAssertTrue(model.items.isEmpty)
    }

    func testCancellationAfterSearchStartsKeepsExistingResults() async {
        let started = expectation(description: "slow search started")
        let release = DispatchSemaphore(value: 0)
        defer { release.signal() }
        let initial = Transcript(sourceFileName: "initial.wav")
        let canceled = Transcript(sourceFileName: "canceled.wav")
        let model = HistorySearchViewModel(
            searchHistory: { query in
                XCTAssertFalse(Thread.isMainThread)
                guard query == "slow" else { return [initial] }
                started.fulfill()
                XCTAssertEqual(release.wait(timeout: .now() + 5), .success)
                return [canceled]
            },
            waitForDebounce: {}
        )
        await model.search(query: "")
        let search = Task { await model.search(query: "slow") }
        await fulfillment(of: [started], timeout: 2)

        // シートを閉じた場合と同じく、結果を待つタスクをキャンセルする。
        search.cancel()
        release.signal()
        await search.value

        XCTAssertEqual(model.items.map(\.id), [initial.id])
    }

    func testNewQueryCancelsPendingSearchTask() async {
        let oldStarted = expectation(description: "old search started")
        let oldRelease = DispatchSemaphore(value: 0)
        let latestStarted = expectation(description: "latest search started")
        let latestTranscript = Transcript(sourceFileName: "latest.wav")
        let oldCancellation = CancellationRecorder()
        let model = HistorySearchViewModel(
            searchHistory: { query in
                if query == "old" {
                    oldStarted.fulfill()
                    let released = oldRelease.wait(timeout: .now() + 5)
                    XCTAssertEqual(released, .success, "古い走査は新しい検索の開始後に解放されること")
                    oldCancellation.record(Task.isCancelled)
                    return [Transcript(sourceFileName: "old.wav")]
                }
                latestStarted.fulfill()
                return [latestTranscript]
            },
            waitForDebounce: {}
        )

        let old = Task { await model.search(query: "old") }
        await fulfillment(of: [oldStarted], timeout: 2)

        // 実行中の走査は中断できないが、完了後に結果を反映しないこと。
        let latest = Task { await model.search(query: "latest") }
        await fulfillment(of: [latestStarted], timeout: 2)
        await latest.value

        oldRelease.signal()
        await old.value

        XCTAssertEqual(model.items.map(\.id), [latestTranscript.id], "古い検索の結果を反映しないこと")
        XCTAssertEqual(oldCancellation.value, true, "新しい検索語で古い走査タスクがキャンセルされること")
    }

    func testCanceledQueryDuringDebounceDoesNotStartSearch() async {
        let started = expectation(description: "debounce started")
        let release = DispatchSemaphore(value: 0)
        let searched = CancellationRecorder()
        let model = HistorySearchViewModel(
            searchHistory: { _ in
                searched.record(false)
                return []
            },
            waitForDebounce: {
                started.fulfill()
                XCTAssertEqual(release.wait(timeout: .now() + 5), .success)
            }
        )

        let search = Task { await model.search(query: "canceled") }
        await fulfillment(of: [started], timeout: 2)
        search.cancel()
        release.signal()
        await search.value

        XCTAssertNil(searched.value, "デバウンス中にキャンセルされた検索は走査を開始しないこと")
    }

    func testHistoryStoreSearchAbortsMidScanWhenCancelledAndPreservesExistingCache() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let reads = HistorySearchReadRecorder()
        let cancelFlag = CancellationRecorder()
        let store = HistoryStore(
            historyRoot: root,
            searchDataLoader: { url in
                let data = try reads.load(url)
                if reads.total >= 1 {
                    cancelFlag.record(true)
                }
                return data
            }
        )
        for index in 0..<5 {
            try store.save(
                Transcript(
                    sourceFileName: "doc-\(index).wav",
                    createdAt: Date(timeIntervalSince1970: 1_700_000_000 + Double(index)),
                    fullText: "needle \(index)"
                )
            )
        }

        let cancelledResults = store.search(query: "needle", isCancelled: { cancelFlag.value == true })
        XCTAssertTrue(cancelledResults.isEmpty)
        XCTAssertEqual(reads.total, 1, "キャンセル後は残りの候補ファイルの走査を打ち切ること")
        XCTAssertEqual(store.searchCacheEntryCountForTesting, 1, "途中キャンセルで既存キャッシュを誤削除しないこと")

        // キャンセル解除後は全件を正常に検索でき、キャッシュ済みの 1 件は再読込しない。
        cancelFlag.record(false)
        let fullResults = store.search(query: "needle", isCancelled: { false })
        XCTAssertEqual(fullResults.count, 5)
        XCTAssertEqual(reads.total, 5)
    }
}
