import Foundation

struct LanguageOption: Identifiable, Sendable, Equatable {
    let id: String
    let displayName: String

    /// Localizable.xcstrings から取得するローカライズ済み表示名。
    var localizedDisplayName: String {
        NSLocalizedString("language.\(id)", comment: "Language display name")
    }
}
