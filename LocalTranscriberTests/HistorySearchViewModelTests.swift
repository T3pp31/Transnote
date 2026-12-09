import Combine
import XCTest

@testable import LocalTranscriber

@MainActor
final class HistorySearchViewModelTests: XCTestCase {
}

actor ManualHistoryDebounce {
    private let started: [XCTestExpectation]
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private var requestCount = 0

    init(started: [XCTestExpectation]) {
        self.started = started
    }

    func wait() async {
        await withCheckedContinuation { continuation in
            let index = requestCount
            requestCount += 1
            waiters.append(continuation)
            if index < started.count {
                started[index].fulfill()
            } else {
                XCTFail("Unexpected debounce request")
            }
        }
    }

    func releaseAll() {
        let pending = waiters
        waiters.removeAll()
        for waiter in pending {
            waiter.resume()
        }
    }
}

final class CancellationRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recorded: Bool?

    var value: Bool? {
        lock.lock()
        defer { lock.unlock() }
        return recorded
    }

    func record(_ isCancelled: Bool) {
        lock.lock()
        recorded = isCancelled
        lock.unlock()
    }
}
