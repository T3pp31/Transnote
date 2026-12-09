import Foundation

struct ModelOption: Identifiable, Sendable, Equatable {
    let id: String
    let displayName: String
    let whisperKitModelName: String

    /// ダウンロードサイズ（バイト）。未設定の場合は nil。
    let downloadSizeBytes: Int64?
    let license: String?
    let distributionSource: String?
    let modelVersion: String?

    init(
        id: String,
        displayName: String,
        whisperKitModelName: String,
        downloadSizeBytes: Int64? = nil,
        license: String? = nil,
        distributionSource: String? = nil,
        modelVersion: String? = nil
    ) {
        self.id = id
        self.displayName = displayName
        self.whisperKitModelName = whisperKitModelName
        self.downloadSizeBytes = downloadSizeBytes
        self.license = license
        self.distributionSource = distributionSource
        self.modelVersion = modelVersion
    }

    /// Localizable.xcstrings から取得するローカライズ済み表示名。
    var localizedDisplayName: String {
        NSLocalizedString("model.\(id)", comment: "Model display name")
    }
}

/// 端末性能に応じて推奨するモデル ID。
/// Defaults.plist の Models との整合は `AppConfig.validationErrors` で検証する。
enum RecommendedModelID: String, CaseIterable, Sendable {
    case tiny
    case base
    case small
}
