import Foundation

extension TranscriptionProgressPhase {
    var localizedDisplayName: String {
        NSLocalizedString(rawValue, comment: "Transcription progress phase")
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
