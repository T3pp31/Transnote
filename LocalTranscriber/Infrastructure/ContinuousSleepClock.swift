import Foundation

/// sleep の唯一の製品コード内実装。時間経過をテストで差し替えられるよう port 越しに注入する。
struct ContinuousSleepClock: SleepClock {

    func sleep(nanoseconds: UInt64) async throws {
        try await Task.sleep(nanoseconds: nanoseconds) // architecture-exempt: ARCH-CONC-001 — SleepClock adapter は sleep の唯一の封じ込め点
    }
}
