import SwiftUI

extension MainWindowViewModel {
    /// クラッシュ復旧用の一時 Transcript を取得する。
    func temporaryTranscriptForRecovery() -> Transcript? {
        historyStore.loadTemporary()
    }

    /// 復旧用一時 Transcript を削除する。
    func clearTemporaryTranscript() {
        historyStore.clearTemporary()
    }

    /// 保存済み Transcript を現在の状態へ復元する。
    func restoreTranscript(_ transcript: Transcript) {
        stopPlayback()
        applyDocumentEvent(.restore(transcript))
        uiState = .done
        progressDisplay = .done()
        confirmFileImport = false
        pendingFileImport = nil
    }

}
