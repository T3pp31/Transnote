/// 同期のブロッキング処理を structured concurrency を保ったまま呼び出し元の actor 外で実行する。
/// nonisolated async 関数は呼び出し側の actor 上では実行されないため、await 地点で cooperative pool へ移る。
/// unstructured な detached task と違い cancellation とタスク階層が維持され、capture も Sendable で検査される。
func offMainActor<T: Sendable>(_ work: @Sendable () throws -> T) async rethrows -> T {
    try work()
}
