import Foundation

struct AppConfig {
    static let shared = AppConfig()
    static let defaultModelsDirectoryName = "Models"
    static let defaultSupportedExtensions = ["wav", "mp3", "m4a", "flac"]
    static let defaultMaxImportFileSizeBytes: Int64 = 524_288_000

    let supportedExtensions: [String]
    let defaultModelID: String
    let defaultLanguageID: String
    let modelsDirectoryName: String
    let models: [ModelOption]
    let languages: [LanguageOption]
    let updateCheckEnabled: Bool
    let expectedGitHubRepository: String
    let githubReleasesAPIURL: URL
    let updateDownloadFallbackURL: URL
    let updateDMGAssetName: String
    let allowedUpdateDownloadHosts: [String]
    let historySearchDebounceNanoseconds: UInt64
    let maxImportFileSizeBytes: Int64

    private static let placeholderURL = URL(string: "about:blank")!

    /// 設定不整合を起動時に明示的に検出するための検証結果。
    /// 空でない場合は LocalTranscriberApp の起動時にログへ出力する。
    var validationErrors: [String] {
        var errors: [String] = []
        if defaultModelID.isEmpty {
            errors.append("defaultModelID is empty")
        } else if !models.contains(where: { $0.id == defaultModelID }) {
            errors.append("defaultModelID '\(defaultModelID)' is not present in Models")
        }
        for recommendedID in RecommendedModelID.allCases.map(\.rawValue)
        where !models.contains(where: { $0.id == recommendedID }) {
            errors.append("recommended model ID '\(recommendedID)' is not present in Models")
        }
        if defaultLanguageID.isEmpty {
            errors.append("defaultLanguageID is empty")
        } else if !languages.contains(where: { $0.id == defaultLanguageID }) {
            errors.append("defaultLanguageID '\(defaultLanguageID)' is not present in Languages")
        }
        if supportedExtensions.isEmpty {
            errors.append("supportedExtensions is empty")
        }
        if updateCheckEnabled {
            if expectedGitHubRepository.isEmpty {
                errors.append("expectedGitHubRepository is empty")
            }
            if githubReleasesAPIURL == Self.placeholderURL {
                errors.append("githubReleasesAPIURL is missing or invalid")
            }
            if updateDownloadFallbackURL == Self.placeholderURL {
                errors.append("updateDownloadFallbackURL is missing or invalid")
            }
            if updateDMGAssetName.isEmpty {
                errors.append("updateDMGAssetName is empty")
            }
            if allowedUpdateDownloadHosts.isEmpty {
                errors.append("allowedUpdateDownloadHosts is empty")
            }
        }
        return errors
    }

    init(bundle: Bundle = .main) {
        self.init(dictionary: Self.loadDefaultsDictionary(from: bundle))
    }

    /// Defaults.plist の内容を正本として構成する。
    /// モデル・言語・URL などの二重定義を避けるため、欠損時はハードコード代替を持たず
    /// 安全側の空値にし、`validationErrors` で設定不備を検出できるようにする。
    init(dictionary data: [String: Any]) {
        supportedExtensions = data["SupportedAudioExtensions"] as? [String] ?? []
        defaultModelID = data["DefaultModelID"] as? String ?? ""
        defaultLanguageID = data["DefaultLanguage"] as? String ?? ""
        modelsDirectoryName = data["ModelsDirectoryName"] as? String ?? "Models"

        models = Self.parseModels(from: data["Models"] as? [[String: Any]] ?? [])
        languages = Self.parseLanguages(from: data["Languages"] as? [[String: Any]] ?? [])

        updateCheckEnabled = data["UpdateCheckEnabled"] as? Bool ?? false
        expectedGitHubRepository = data["ExpectedGitHubRepository"] as? String ?? ""
        githubReleasesAPIURL = Self.url(from: data["GitHubReleasesAPIURL"] as? String)
        updateDownloadFallbackURL = Self.url(from: data["UpdateDownloadFallbackURL"] as? String)
        updateDMGAssetName = data["UpdateDMGAssetName"] as? String ?? ""
        allowedUpdateDownloadHosts = data["AllowedUpdateDownloadHosts"] as? [String] ?? []
        historySearchDebounceNanoseconds = UInt64(
            max(0, Self.int64(from: data["HistorySearchDebounceNanoseconds"], fallback: 0)))
        maxImportFileSizeBytes = Self.int64(from: data["MaxImportFileSizeBytes"], fallback: 0)
    }

    private final class BundleToken {}

    private static func loadDefaultsDictionary(from bundle: Bundle) -> [String: Any] {
        if let bundledURL = bundle.url(forResource: "Defaults", withExtension: "plist"),
            let loaded = NSDictionary(contentsOf: bundledURL) as? [String: Any]
        {
            return loaded
        }
        // Bundle.main がテストランナー等を指す場合でも、アプリバンドル同梱の Defaults.plist を正本として参照する。
        if bundle == .main {
            let appBundle = Bundle(for: BundleToken.self)
            if let appBundledURL = appBundle.url(forResource: "Defaults", withExtension: "plist"),
                let loaded = NSDictionary(contentsOf: appBundledURL) as? [String: Any]
            {
                return loaded
            }
        }
        #if DEBUG
            // #filePath: .../Transnote/LocalTranscriber/Domain/AppConfig.swift
            let developmentPlistURL = URL(fileURLWithPath: #filePath)
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .deletingLastPathComponent()
                .appendingPathComponent("Config/Defaults.plist")
            if let loaded = NSDictionary(contentsOf: developmentPlistURL) as? [String: Any] {
                return loaded
            }
        #endif
        return [:]
    }

    init(
        supportedExtensions: [String],
        defaultModelID: String,
        defaultLanguageID: String,
        modelsDirectoryName: String,
        models: [ModelOption],
        languages: [LanguageOption],
        updateCheckEnabled: Bool,
        expectedGitHubRepository: String,
        githubReleasesAPIURL: URL,
        updateDownloadFallbackURL: URL,
        updateDMGAssetName: String,
        allowedUpdateDownloadHosts: [String],
        maxImportFileSizeBytes: Int64,
        historySearchDebounceNanoseconds: UInt64 = 0
    ) {
        self.supportedExtensions = supportedExtensions
        self.defaultModelID = defaultModelID
        self.defaultLanguageID = defaultLanguageID
        self.modelsDirectoryName = modelsDirectoryName
        self.models = models
        self.languages = languages
        self.updateCheckEnabled = updateCheckEnabled
        self.expectedGitHubRepository = expectedGitHubRepository
        self.githubReleasesAPIURL = githubReleasesAPIURL
        self.updateDownloadFallbackURL = updateDownloadFallbackURL
        self.updateDMGAssetName = updateDMGAssetName
        self.allowedUpdateDownloadHosts = allowedUpdateDownloadHosts
        self.maxImportFileSizeBytes = maxImportFileSizeBytes
        self.historySearchDebounceNanoseconds = historySearchDebounceNanoseconds
    }

    private static func int64(from value: Any?, fallback: Int64) -> Int64 {
        if let number = value as? NSNumber {
            return number.int64Value
        }
        return fallback
    }

    private static func url(from string: String?) -> URL {
        if let string, !string.isEmpty, let url = URL(string: string) {
            return url
        }
        return placeholderURL
    }

    private static func parseModels(from raw: [[String: Any]]) -> [ModelOption] {
        raw.compactMap { item in
            guard let id = item["id"] as? String,
                let displayName = item["displayName"] as? String,
                let whisperKitModelName = item["whisperKitModelName"] as? String
            else {
                return nil
            }
            let size = (item["downloadSizeBytes"] as? NSNumber)?.int64Value
            let license = item["license"] as? String
            let source = item["distributionSource"] as? String
            let version = item["modelVersion"] as? String
            return ModelOption(
                id: id,
                displayName: displayName,
                whisperKitModelName: whisperKitModelName,
                downloadSizeBytes: size,
                license: license,
                distributionSource: source,
                modelVersion: version
            )
        }
    }

    private static func parseLanguages(from raw: [[String: Any]]) -> [LanguageOption] {
        raw.compactMap { item in
            guard let id = item["id"] as? String,
                let displayName = item["displayName"] as? String
            else {
                return nil
            }
            return LanguageOption(id: id, displayName: displayName)
        }
    }
}
