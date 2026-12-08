import Foundation

/// sleep の唯一の製品コード内実装。時間経過をテストで差し替えられるよう port 越しに注入する。
struct ContinuousSleepClock: SleepClock {
    init() {}

    func sleep(nanoseconds: UInt64) async throws {
        try await Task.sleep(nanoseconds: nanoseconds)
    }
}
