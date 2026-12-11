import Combine
import Foundation

/// ドロップ取込と「ファイルを開く」パネル選択の競合を世代トークンで調停する。
@MainActor
final class FileDropCoordinator: ObservableObject {
    @Published var dropErrorMessage: String?
    @Published private(set) var isImportingDrop = false
    private(set) var dropGeneration = 0

    func beginDrop() -> Int {
        dropErrorMessage = nil
        dropGeneration += 1
        isImportingDrop = true
        return dropGeneration
    }

    /// 進行中のドロップ取込を無効化し、以後のドロップをブロックしないよう状態を解除する。
    func invalidateInFlightDrop() {
        dropGeneration += 1
        isImportingDrop = false
        dropErrorMessage = nil
    }

    func selectFileFromPanel(url: URL, onFileSelected: (URL, String?, URL?) -> Void) {
        invalidateInFlightDrop()
        onFileSelected(url, nil, nil)
    }

    func completeDrop(
        generation: Int,
        isBusy: Bool,
        orphanImportedURL: URL? = nil,
        cleanupOrphan: (URL) -> Void,
        update: () -> Void
    ) {
        guard generation == dropGeneration else {
            // 新しい選択や後続ドロップにより無効化された古い完了は反映せず、不要コピーだけ片付ける。
            if let orphanImportedURL {
                cleanupOrphan(orphanImportedURL)
            }
            return
        }

        isImportingDrop = false
        guard !isBusy else {
            if let orphanImportedURL {
                cleanupOrphan(orphanImportedURL)
            }
            return
        }

        update()
    }
}
