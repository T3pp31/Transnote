import Foundation

extension TranscriptionProgressPhase {
    /// Localizable.xcstrings から取得するローカライズ済み表示名。
    /// rawValue は安定識別子なので、識別子と表示文言（ローカライズキー）の対応はここで明示する。
    var localizedDisplayName: String {
        switch self {
        case .initializing:
            return NSLocalizedString("準備中…", comment: "Transcription progress phase")
        case .loadingModel:
            return NSLocalizedString("モデルを読み込み中…", comment: "Transcription progress phase")
        case .downloadingModel:
            return NSLocalizedString("モデルをダウンロード中…", comment: "Transcription progress phase")
        case .convertingAudio:
            return NSLocalizedString("音声を変換中…", comment: "Transcription progress phase")
        case .transcribing:
            return NSLocalizedString("文字起こし中…", comment: "Transcription progress phase")
        case .finished:
            return NSLocalizedString("完了", comment: "Transcription progress phase")
        }
    }
}

extension LanguageOption {
    /// Localizable.xcstrings から取得するローカライズ済み表示名。
    var localizedDisplayName: String {
        NSLocalizedString("language.\(id)", comment: "Language display name")
    }
}

extension ModelOption {
    /// Localizable.xcstrings から取得するローカライズ済み表示名。
    var localizedDisplayName: String {
        NSLocalizedString("model.\(id)", comment: "Model display name")
    }
}
