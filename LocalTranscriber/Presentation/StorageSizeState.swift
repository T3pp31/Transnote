import Foundation

/// StorageRow が MainActor 上で更新する表示状態。完了順ではなく開始世代で結果を選ぶ。
struct StorageSizeState {
    private(set) var sizeText = NSLocalizedString("計算中…", comment: "Storage size calculation in progress")
    private(set) var isCalculating = true
    private(set) var isClearing = false
    private var generation = 0

    mutating func beginRefresh() -> Int? {
        // クリア処理自身が削除後のサイズを測るため、途中の再計算は開始しない。
        guard !isClearing else { return nil }
        return beginCalculation()
    }

    mutating func finishRefresh(bytes: Int64, generation: Int) {
        guard generation == self.generation else { return }
        isCalculating = false
        sizeText = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    mutating func beginClear() -> Int {
        isClearing = true
        // 確認ダイアログ表示中に始まった再計算も、この世代更新で無効にする。
        return beginCalculation()
    }

    @MainActor
    mutating func finishClear(
        succeeded: Bool,
        bytes: Int64,
        generation: Int,
        onCleared: (() -> Void)?
    ) {
        guard generation == self.generation else { return }
        isClearing = false
        isCalculating = false
        sizeText =
            succeeded
            ? ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            : NSLocalizedString("削除できませんでした", comment: "Storage deletion failed")
        if succeeded {
            onCleared?()
        }
    }

    private mutating func beginCalculation() -> Int {
        generation += 1
        isCalculating = true
        sizeText = NSLocalizedString("計算中…", comment: "Storage size calculation in progress")
        return generation
    }
}
