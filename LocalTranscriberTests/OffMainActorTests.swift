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
        let task = Task {
            try await offMainActor {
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
