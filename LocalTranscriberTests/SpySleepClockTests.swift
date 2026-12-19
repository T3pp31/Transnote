import XCTest

@testable import LocalTranscriber

/// 実時間を待たずに呼び出し引数だけ記録する SleepClock。
/// リトライのバックオフ待機値やトースト自動消滅の配線を決定的に検証するためのもの。
final class SpySleepClock: SleepClock, @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: [UInt64] = []

    var sleepCalls: [UInt64] {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func sleep(nanoseconds: UInt64) async throws {
        lock.lock()
        recorded.append(nanoseconds)
        lock.unlock()
        // 実時間は待たない。キャンセルだけ即時に伝播させる。
        try Task.checkCancellation()
    }
}

/// トーストの自動消滅タイミングを手動で進める SleepClock。
/// 連続表示時に古い sleep が新しいトーストへ干渉しないことを決定的に検証する。
final class ManualSleepClock: SleepClock, @unchecked Sendable {
    private let lock = NSLock()
    private var pending: [UUID: CheckedContinuation<Void, Error>] = [:]
    private var cancelledIDs: Set<UUID> = []
    private var order: [UUID] = []

    var pendingCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return pending.count
    }

    func sleep(nanoseconds _: UInt64) async throws {
        let id = UUID()
        try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { (continuation: CheckedContinuation<Void, Error>) in
                lock.lock()
                let wasCancelled = cancelledIDs.contains(id)
                if wasCancelled {
                    cancelledIDs.remove(id)
                } else {
                    pending[id] = continuation
                    order.append(id)
                }
                lock.unlock()
                if wasCancelled {
                    continuation.resume(throwing: CancellationError())
                }
            }
        } onCancel: {
            lock.lock()
            let continuation = pending.removeValue(forKey: id)
            if continuation == nil {
                cancelledIDs.insert(id)
            }
            order.removeAll { $0 == id }
            lock.unlock()
            continuation?.resume(throwing: CancellationError())
        }
    }

    @discardableResult
    func releaseOldest() -> Bool {
        lock.lock()
        guard let id = order.first else {
            lock.unlock()
            return false
        }
        order.removeFirst()
        let continuation = pending.removeValue(forKey: id)
        lock.unlock()
        continuation?.resume(returning: ())
        return continuation != nil
    }
}

private final class SpyAttemptCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    @discardableResult
    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}

final class SpySleepClockTests: XCTestCase {
    private var temporaryRoot: URL!

    override func setUpWithError() throws {
        temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryRoot)
        temporaryRoot = nil
    }

    func testRetryBackoffPassesComputedDelaysToSleepClock() async throws {
        let availability = ModelAvailabilityService(modelsRoot: temporaryRoot)
        let spy = SpySleepClock()
        let attempts = SpyAttemptCounter()
        let service = ModelDownloadService(
            modelsRoot: temporaryRoot,
            modelAvailability: availability,
            downloadModel: { _, _, _ in
                attempts.increment()
                throw URLError(.timedOut)
            },
            verifyModelIntegrity: { _, _ in },
            retryDelayNanoseconds: { attempt in UInt64(attempt) * 1_000_000_000 },
            sleepClock: spy
        )

        do {
            _ = try await service.downloadIfNeeded(whisperKitModelName: "base", modelDisplayName: "Base")
            XCTFail("リトライ尽きで失敗すること")
        } catch let error as URLError {
            XCTAssertEqual(error.code, .timedOut)
        }

        // 3回試行・2回リトライ。attempt 1, 2 の失敗後に計算された待機値がそのまま port へ渡ること。
        XCTAssertEqual(attempts.value, 3)
        XCTAssertEqual(spy.sleepCalls, [1_000_000_000, 2_000_000_000])
    }

    @MainActor
    func testToastAutoDismissPassesDismissAfterNanosecondsToSleepClock() async throws {
        let spy = SpySleepClock()
        let viewModel = makeTestMainWindowViewModel(sleepClock: spy)

        viewModel.showToast("テスト")
        XCTAssertNotNil(viewModel.toast)
        // action なし toast の自動消滅時間（FeedbackReducerTests が 2.5s に固定している値）
        let expected: UInt64 = 2_500_000_000

        // スパイは即時復帰するため、ポーリングで dismiss の完了を待つ。
        let deadline = Date().addingTimeInterval(3)
        while viewModel.toast != nil, Date() < deadline {
            await Task.yield()
        }

        XCTAssertEqual(spy.sleepCalls, [expected], "toast の dismissAfterNanoseconds がそのまま sleepClock へ渡ること")
        XCTAssertNil(viewModel.toast, "sleep 完了後に toast が消えること")
    }

    @MainActor
    func testConsecutiveToastsDoNotInheritStaleDismissalOrAction() async throws {
        let clock = ManualSleepClock()
        let viewModel = makeTestMainWindowViewModel(sleepClock: clock)

        viewModel.showToast("A", action: (label: "Aを開く", handler: {}))
        let firstID = try XCTUnwrap(viewModel.toast?.id)
        try await waitForCondition { clock.pendingCount == 1 }

        viewModel.showToast("B", action: (label: "Bを開く", handler: {}))
        let secondID = try XCTUnwrap(viewModel.toast?.id)
        XCTAssertNotEqual(firstID, secondID)
        try await waitForCondition { clock.pendingCount == 1 }

        // 古いトースト ID の dismiss は新しいトーストとアクションを消さない。
        viewModel.applyFeedbackEvent(.dismissToast(id: firstID))
        XCTAssertEqual(viewModel.toast?.id, secondID)
        XCTAssertEqual(viewModel.toastAction?.id, secondID)
        XCTAssertEqual(viewModel.toast?.action?.label, "Bを開く")

        // 残っている sleep は新しいトーストのものだけなので、解放すると B だけが消える。
        XCTAssertTrue(clock.releaseOldest())
        try await waitForCondition { viewModel.toast == nil }
        XCTAssertNil(viewModel.toastAction)
    }

    @MainActor
    private func waitForCondition(
        timeout: TimeInterval = 2,
        condition: @escaping () -> Bool
    ) async throws {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() { return }
            try await Task.sleep(nanoseconds: 10_000_000)
        }
        XCTFail("Condition not met within timeout")
    }
}
