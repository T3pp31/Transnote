import SwiftUI

extension MainWindowViewModel {
    /// Full Text 編集内容を currentTranscript の fullText と segments の両方に同期する。
    func updateTranscriptText(_ newText: String) {
        applyDocumentEvent(.updateTranscriptText(newText))
    }

    /// セグメントのテキストを更新し、currentTranscript と全文に同期する。
    /// 同一セグメントへの連続入力では編集用ドラフトバッファだけを O(1) で更新し、
    /// セグメント配列の COW コピーと全文の線形インデックス走査・再結合を回避する。
    func updateSegmentText(id: UUID, text: String) {
        applyDocumentEvent(.updateSegmentText(id: id, text: text))
    }

    func copyTranscript() {
        systemActions.copyText(transcriptText)
        showToast(NSLocalizedString("文字起こし結果をコピーしました", comment: "Transcript copied toast"))
    }

}
