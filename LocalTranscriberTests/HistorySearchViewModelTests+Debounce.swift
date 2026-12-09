import Combine
import XCTest

@testable import LocalTranscriber

extension HistorySearchViewModelTests {
    func testOnlyLatestSearchPublishesRegardlessOfCompletionOrder() async {
        for oldCompletesFirst in [true, false] {
            let oldStarted = expectation(description: "old search started")
            let latestStarted = expectation(description: "latest search started")
            let releaseOld = DispatchSemaphore(value: 0)
            let releaseLatest = DispatchSemaphore(value: 0)
            let oldTranscript = Transcript(sourceFileName: "old.wav")
            let latestTranscript = Transcript(sourceFileName: "latest.wav")
            let model = HistorySearchViewModel(
                searchHistory: { query in
                    XCTAssertFalse(Thread.isMainThread)
                    if query == "old" {
                        oldStarted.fulfill()
                        XCTAssertEqual(releaseOld.wait(timeout: .now() + 5), .success)
                        return [oldTranscript]
                    }
                    latestStarted.fulfill()
                    XCTAssertEqual(releaseLatest.wait(timeout: .now() + 5), .success)
                    return [latestTranscript]
                },
                waitForDebounce: {}
            )
            defer {
                releaseOld.signal()
                releaseLatest.signal()
            }

            let old = Task { await model.search(query: "old") }
            await fulfillment(of: [oldStarted], timeout: 2)
            let latest = Task { await model.search(query: "latest") }
            await fulfillment(of: [latestStarted], timeout: 2)

            // 同期検索が待機中でも MainActor は次の入力を処理できる。
            if oldCompletesFirst {
                releaseOld.signal()
                await old.value
                XCTAssertTrue(model.items.isEmpty)
                releaseLatest.signal()
                await latest.value
            } else {
                releaseLatest.signal()
                await latest.value
                releaseOld.signal()
                await old.value
            }
            XCTAssertEqual(model.items.map(\.id), [latestTranscript.id])
        }
    }

    func testEmptyQueryLoadsWithoutDebounce() async {
        let transcript = Transcript(sourceFileName: "recent.wav")
        let model = HistorySearchViewModel(
            searchHistory: { query in
                XCTAssertFalse(Thread.isMainThread)
                XCTAssertEqual(query, "")
                return [transcript]
            },
            waitForDebounce: { XCTFail("Recent history must load without a debounce delay") }
        )

        await model.search(query: "")

        XCTAssertEqual(model.items.map(\.id), [transcript.id])
    }

    func testHistorySheetEmptyStateMessageDistinguishesEmptyQueryAndNoSearchMatches() {
        XCTAssertEqual(
            HistorySheetEmptyState.message(for: ""),
            L("履歴はまだありません。", comment: "No transcription history yet")
        )
        XCTAssertEqual(
            HistorySheetEmptyState.message(for: "nonexistent"),
            L("該当する履歴がありません。", comment: "No matching history search results")
        )
        XCTAssertEqual(
            HistorySheetEmptyState.message(for: " "),
            L("該当する履歴がありません。", comment: "No matching history search results")
        )
    }
}
