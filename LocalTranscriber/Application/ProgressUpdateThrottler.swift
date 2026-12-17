import Foundation

/// 推論バックエンドからの高頻度通知を UI 更新に適した頻度へ間引く。
/// phase 遷移と最終通知は UI 状態の整合に必要なので間引かない。
// architecture-exempt: ARCH-CONC-003 — 全可変状態は lock (NSLock) の内側のみで参照・更新される封じ込め点
final class ProgressUpdateThrottler: @unchecked Sendable {
    private let lock = NSLock()
    private let intervalNanoseconds: UInt64
    private var lastEmittedUptimeNanoseconds: UInt64?
    private var lastPhase: TranscriptionProgressPhase?

    init(intervalNanoseconds: UInt64) {
        self.intervalNanoseconds = intervalNanoseconds
    }

    func shouldForward(
        _ update: TranscriptionProgressUpdate,
        uptimeNanoseconds: UInt64 = DispatchTime.now().uptimeNanoseconds
    ) -> Bool {
        lock.lock()
        defer { lock.unlock() }

        if update.phase == .finished || update.fraction >= 1.0 {
            lastEmittedUptimeNanoseconds = uptimeNanoseconds
            lastPhase = update.phase
            return true
        }
        if lastPhase != update.phase {
            lastEmittedUptimeNanoseconds = uptimeNanoseconds
            lastPhase = update.phase
            return true
        }
        guard let lastEmittedUptimeNanoseconds else {
            self.lastEmittedUptimeNanoseconds = uptimeNanoseconds
            return true
        }
        guard uptimeNanoseconds - lastEmittedUptimeNanoseconds >= intervalNanoseconds else {
            return false
        }
        self.lastEmittedUptimeNanoseconds = uptimeNanoseconds
        return true
    }
}
