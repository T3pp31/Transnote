import Combine
import Foundation

/// ViewModel から参照・変更するアプリ設定の抽象。テスト・DI に用いる。
/// 永続化対象の設定値と、その解決に必要な選択肢を公開する。
/// 推奨モデルなど設定画面向けの派生情報は具象 AppSettings で提供する。
@MainActor
protocol AppSettingsProviding: AnyObject, ObservableObject {
    var selectedModelID: String { get set }
    var selectedLanguageID: String { get set }
    var updateCheckEnabled: Bool { get set }
    var defaultExportFormat: ExportFormat { get set }
    var models: [ModelOption] { get }
    var languages: [LanguageOption] { get }
    var supportedExtensions: [String] { get }
    var selectedModel: ModelOption? { get }
    var selectedLanguage: LanguageOption? { get }
    var vadEnabled: Bool { get set }
    func persist()
}

@MainActor
final class AppSettings: ObservableObject, AppSettingsProviding {
    @Published var selectedModelID: String
    @Published var selectedLanguageID: String
    @Published var updateCheckEnabled: Bool
    @Published var defaultExportFormat: ExportFormat
    @Published var vadEnabled: Bool

    let models: [ModelOption]
    let languages: [LanguageOption]
    let supportedExtensions: [String]

    private let defaults: UserDefaults
    private let defaultModelID: String
    private let physicalMemoryGBProvider: () -> Double
    private let processorCountProvider: () -> Int
    private let modelKey = "selectedModelID"
    private let languageKey = "selectedLanguageID"
    private let updateCheckKey = "updateCheckEnabled"
    private let defaultExportFormatKey = "defaultExportFormat"
    private let vadKey = "vadEnabled"

    init(
        config: AppConfig = AppConfig(),
        defaults: UserDefaults = .standard,
        physicalMemoryGBProvider: @escaping () -> Double = {
            Double(ProcessInfo.processInfo.physicalMemory) / (1024 * 1024 * 1024)
        },
        processorCountProvider: @escaping () -> Int = {
            ProcessInfo.processInfo.processorCount
        }
    ) {
        self.defaults = defaults
        defaultModelID = config.defaultModelID
        self.physicalMemoryGBProvider = physicalMemoryGBProvider
        self.processorCountProvider = processorCountProvider
        models = config.models
        languages = config.languages
        supportedExtensions = config.supportedExtensions

        let defaultModel = config.defaultModelID
        let defaultLanguage = config.defaultLanguageID

        selectedModelID = defaults.string(forKey: modelKey) ?? defaultModel
        selectedLanguageID = defaults.string(forKey: languageKey) ?? defaultLanguage
        updateCheckEnabled = defaults.object(forKey: updateCheckKey) as? Bool ?? config.updateCheckEnabled
        if let raw = defaults.string(forKey: defaultExportFormatKey),
            let format = ExportFormat(rawValue: raw)
        {
            defaultExportFormat = format
        } else {
            defaultExportFormat = .txt
        }
        vadEnabled = defaults.object(forKey: vadKey) as? Bool ?? config.defaultVADEnabled

        // 既定 ID も一覧に存在しない場合は、利用可能な先頭の選択肢へ戻す。
        if !models.contains(where: { $0.id == selectedModelID }) {
            selectedModelID =
                models.first(where: { $0.id == defaultModel })?.id
                ?? models.first?.id
                ?? defaultModel
        }
        if !languages.contains(where: { $0.id == selectedLanguageID }) {
            selectedLanguageID =
                languages.first(where: { $0.id == defaultLanguage })?.id
                ?? languages.first?.id
                ?? defaultLanguage
        }
    }

    var selectedModel: ModelOption? {
        models.first { $0.id == selectedModelID }
    }

    /// RAM・CPUコア数に基づく推奨モデル ID。
    /// - 16GB 以上または 12 コア以上: small
    /// - 8GB 以上: base
    /// - それ以外: tiny
    var recommendedModelID: String {
        Self.recommendedModelID(
            memoryGB: physicalMemoryGBProvider(),
            processorCount: processorCountProvider()
        )
    }

    nonisolated static func recommendedModelID(memoryGB: Double, processorCount: Int) -> String {
        if memoryGB >= 16 || processorCount >= 12 {
            return RecommendedModelID.small.rawValue
        }
        if memoryGB >= 8 {
            return RecommendedModelID.base.rawValue
        }
        return RecommendedModelID.tiny.rawValue
    }

    var recommendedModel: ModelOption? {
        // モデル構成が変わって推奨IDが存在しない場合は既定モデルへフォールバックする。
        models.first { $0.id == recommendedModelID }
            ?? models.first { $0.id == defaultModelID }
            ?? models.first
    }

    var selectedLanguage: LanguageOption? {
        languages.first { $0.id == selectedLanguageID }
    }

    func persist() {
        defaults.set(selectedModelID, forKey: modelKey)
        defaults.set(selectedLanguageID, forKey: languageKey)
        defaults.set(updateCheckEnabled, forKey: updateCheckKey)
        defaults.set(defaultExportFormat.rawValue, forKey: defaultExportFormatKey)
        defaults.set(vadEnabled, forKey: vadKey)
    }
}
