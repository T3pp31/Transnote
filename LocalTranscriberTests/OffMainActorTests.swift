import XCTest

@testable import LocalTranscriber

final class OffMainActorTests: XCTestCase {
    @MainActor
    func testOffMainActorRunsWorkOutsideMainThread() async {
        let ranOnMainThread = await offMainActor { Thread.isMainThread }
        XCTAssertFalse(ranOnMainThread, "offMainActor の同期処理はメインスレッド外で実行されること")
    }

    func testOffMainActorPropagatesErrors() async {
        struct SampleError: Error {}
        do {
            _ = try await offMainActor { () throws -> Int in throw SampleError() }
            XCTFail("エラーが伝播すること")
        } catch is SampleError {
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }

    func testOffMainActorObservesCallerCancellation() async {
        // cancel() とクロージャ実行の順序に依存しないよう、
        // キャンセルされるまで待機してから伝播を確認する（順序が逆でも検出できる）。
        let task = Task {
            try await offMainActor {
                let deadline = Date().addingTimeInterval(5)
                while !Task.isCancelled, Date() < deadline {
                    Thread.sleep(forTimeInterval: 0.001)
                }
                try Task.checkCancellation()
            }
        }
        task.cancel()
        do {
            try await task.value
            XCTFail("キャンセルが構造化タスクへ伝播すること")
        } catch is CancellationError {
        } catch {
            XCTFail("unexpected error: \(error)")
        }
    }
}
