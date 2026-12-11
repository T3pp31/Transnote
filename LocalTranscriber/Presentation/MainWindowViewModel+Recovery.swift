import SwiftUI

extension MainWindowViewModel {
    /// クラッシュ復旧用の一時 Transcript を取得する。
    func temporaryTranscriptForRecovery() async -> Transcript? {
        let historyStore = historyStore
        return await offMainActor {
            historyStore.loadTemporary()
        }
    }

    /// 復旧用一時 Transcript を削除する。
    func clearTemporaryTranscript() {
        historyStore.clearTemporary()
    }

    /// 保存済み Transcript を現在の状態へ復元する。
    func restoreTranscript(_ transcript: Transcript) {
        guard !isBusy else { return }
        stopPlayback()
        if let selectedFile, selectedFile.fileName != transcript.sourceFileName {
            self.selectedFile = nil
            refreshSelectedFileAvailability()
        }
        applyDocumentEvent(.restore(transcript))
        uiState = .done
        progressDisplay = .done()
        confirmFileImport = false
        pendingFileImport = nil
    }

    /// 復元と同時に、復元前の完了結果を参照する古い復旧データを無効化する。
    func restoreTranscriptAndClearTemporary(_ transcript: Transcript) {
        guard !isBusy else { return }
        historyStore.clearTemporary()
        restoreTranscript(transcript)
    }

}
