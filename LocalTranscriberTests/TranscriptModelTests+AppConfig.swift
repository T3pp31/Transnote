import XCTest

@testable import LocalTranscriber

extension TranscriptModelTests {
    func testAppConfigDefaultValues() throws {
        let config = AppConfig()
        XCTAssertTrue(config.validationErrors.isEmpty, "Defaults.plist の設定に不整合がないこと: \(config.validationErrors)")
        XCTAssertFalse(config.supportedExtensions.isEmpty)
        XCTAssertFalse(config.models.isEmpty)
        XCTAssertFalse(config.languages.isEmpty)
        XCTAssertFalse(config.defaultModelID.isEmpty)
        XCTAssertEqual(config.modelsDirectoryName, "Models")

        // Defaults.plist の正本と全主要項目が一致していることを検証する。
        let appBundle = Bundle(for: AppSettings.self)
        let plistURL = try XCTUnwrap(appBundle.url(forResource: "Defaults", withExtension: "plist"))
        let plist = try XCTUnwrap(NSDictionary(contentsOf: plistURL) as? [String: Any])
        XCTAssertEqual(config.supportedExtensions, plist["SupportedAudioExtensions"] as? [String])
        XCTAssertEqual(config.defaultModelID, plist["DefaultModelID"] as? String)
        XCTAssertEqual(config.defaultLanguageID, plist["DefaultLanguage"] as? String)
        XCTAssertEqual(config.expectedGitHubRepository, plist["ExpectedGitHubRepository"] as? String)
        XCTAssertEqual(config.githubReleasesAPIURL.absoluteString, plist["GitHubReleasesAPIURL"] as? String)
        XCTAssertEqual(config.updateDownloadFallbackURL.absoluteString, plist["UpdateDownloadFallbackURL"] as? String)
        XCTAssertEqual(config.updateDMGAssetName, plist["UpdateDMGAssetName"] as? String)
        XCTAssertEqual(config.allowedUpdateDownloadHosts, plist["AllowedUpdateDownloadHosts"] as? [String])
        XCTAssertEqual(config.models.count, (plist["Models"] as? [[String: Any]])?.count)
        XCTAssertEqual(config.languages.count, (plist["Languages"] as? [[String: Any]])?.count)
    }

    func testAppConfigEmptyDictionaryDoesNotUseHardcodedDuplicatesAndReportsValidationErrors() {
        let emptyConfig = AppConfig(dictionary: [:])

        XCTAssertTrue(emptyConfig.models.isEmpty, "ハードコードされた代替モデル一覧を持たないこと")
        XCTAssertTrue(emptyConfig.languages.isEmpty, "ハードコードされた代替言語一覧を持たないこと")
        XCTAssertTrue(emptyConfig.supportedExtensions.isEmpty)
        XCTAssertEqual(emptyConfig.defaultModelID, "")
        XCTAssertEqual(emptyConfig.defaultLanguageID, "")
        XCTAssertFalse(emptyConfig.updateCheckEnabled, "設定欠損時は更新確認を安全側に無効化すること")
        XCTAssertTrue(emptyConfig.allowedUpdateDownloadHosts.isEmpty)
        XCTAssertFalse(emptyConfig.validationErrors.isEmpty)
        XCTAssertTrue(emptyConfig.validationErrors.contains("defaultModelID is empty"))
        XCTAssertTrue(emptyConfig.validationErrors.contains("defaultLanguageID is empty"))
        XCTAssertTrue(emptyConfig.validationErrors.contains("supportedExtensions is empty"))

        // UpdateCheckEnabled のみ true で URL 等が欠損している場合も検証エラーを返すこと。
        let partialUpdateConfig = AppConfig(dictionary: ["UpdateCheckEnabled": true])
        XCTAssertTrue(partialUpdateConfig.validationErrors.contains("expectedGitHubRepository is empty"))
        XCTAssertTrue(partialUpdateConfig.validationErrors.contains("githubReleasesAPIURL is missing or invalid"))
        XCTAssertTrue(partialUpdateConfig.validationErrors.contains("updateDownloadFallbackURL is missing or invalid"))
        XCTAssertTrue(partialUpdateConfig.validationErrors.contains("updateDMGAssetName is empty"))
        XCTAssertTrue(partialUpdateConfig.validationErrors.contains("allowedUpdateDownloadHosts is empty"))
    }

    func testAppConfigReportsRecommendedModelIDsMissingFromModels() {
        func modelEntry(_ id: String) -> [String: Any] {
            ["id": id, "displayName": id, "whisperKitModelName": id]
        }
        let completeConfig = AppConfig(dictionary: [
            "DefaultModelID": "base",
            "Models": RecommendedModelID.allCases.map { modelEntry($0.rawValue) },
        ])
        XCTAssertFalse(completeConfig.validationErrors.contains { $0.hasPrefix("recommended model ID") })

        let missingSmallConfig = AppConfig(dictionary: [
            "DefaultModelID": "base",
            "Models": [modelEntry("tiny"), modelEntry("base")],
        ])
        let missingSmallErrors = missingSmallConfig.validationErrors
        XCTAssertTrue(missingSmallErrors.contains("recommended model ID 'small' is not present in Models"))
        XCTAssertFalse(missingSmallErrors.contains("recommended model ID 'tiny' is not present in Models"))
        XCTAssertFalse(missingSmallErrors.contains("recommended model ID 'base' is not present in Models"))
    }

    func testLargeV3ModelNamesMatchConfiguredVariants() throws {
        let appBundle = Bundle(for: MainWindowViewModel.self)
        let config = AppConfig(bundle: appBundle)
        let expectedModels: [(id: String, displayName: String, variant: String)] = [
            ("large-v3-compressed", "Large v3 (compressed)", "large-v3-v20240930_626MB"),
            ("large-v3-turbo", "Large v3 Turbo", "large-v3-v20240930_turbo"),
            ("large-v3-turbo-compressed", "Large v3 Turbo (compressed)", "large-v3-v20240930_turbo_632MB"),
        ]

        for expected in expectedModels {
            let model = try XCTUnwrap(config.models.first { $0.id == expected.id })
            XCTAssertEqual(model.displayName, expected.displayName, expected.id)
            XCTAssertEqual(model.whisperKitModelName, expected.variant, expected.id)

            // 実行環境の優先言語に依存せず、設定画面が使う日英両方の表示名を検証する。
            for language in ["ja", "en"] {
                let localizationURL = try XCTUnwrap(
                    appBundle.url(forResource: language, withExtension: "lproj")
                )
                let localizationBundle = try XCTUnwrap(Bundle(url: localizationURL))
                XCTAssertEqual(
                    localizationBundle.localizedString(forKey: "model.\(model.id)", value: nil, table: nil),
                    expected.displayName,
                    "\(model.id) (\(language))"
                )
            }
        }
    }

    func testAppConfigCustomInit() {
        let config = AppConfig(
            supportedExtensions: ["wav"],
            defaultModelID: "tiny",
            defaultLanguageID: "en",
            modelsDirectoryName: "Models",
            models: [ModelOption(id: "tiny", displayName: "Tiny", whisperKitModelName: "tiny")],
            languages: [LanguageOption(id: "en", displayName: "English")],
            updateCheckEnabled: true,
            expectedGitHubRepository: "T3pp31/Transnote",
            githubReleasesAPIURL: URL(string: "https://api.github.com/repos/T3pp31/Transnote/releases/latest")!,
            updateDownloadFallbackURL: URL(string: "https://github.com/T3pp31/Transnote")!,
            updateDMGAssetName: "Transnote.dmg",
            allowedUpdateDownloadHosts: ["github.com", "objects.githubusercontent.com"],
            maxImportFileSizeBytes: 524_288_000
        )
        XCTAssertEqual(config.supportedExtensions, ["wav"])
        XCTAssertEqual(config.defaultModelID, "tiny")
        XCTAssertEqual(config.models.count, 1)
    }

    func testAppConfigDictionaryInitMatchesMemberwiseInitValues() {
        let model = ModelOption(id: "tiny", displayName: "Tiny", whisperKitModelName: "tiny")
        let language = LanguageOption(id: "en", displayName: "English")
        let apiURL = URL(string: "https://api.github.com/repos/T3pp31/Transnote/releases/latest")!
        let downloadURL = URL(string: "https://github.com/T3pp31/Transnote")!
        let dictionaryConfig = AppConfig(dictionary: [
            "SupportedAudioExtensions": ["wav"],
            "DefaultModelID": "tiny",
            "DefaultLanguage": "en",
            "ModelsDirectoryName": "CustomModels",
            "Models": [["id": "tiny", "displayName": "Tiny", "whisperKitModelName": "tiny"]],
            "Languages": [["id": "en", "displayName": "English"]],
            "UpdateCheckEnabled": true,
            "ExpectedGitHubRepository": "T3pp31/Transnote",
            "GitHubReleasesAPIURL": apiURL.absoluteString,
            "UpdateDownloadFallbackURL": downloadURL.absoluteString,
            "UpdateDMGAssetName": "Transnote.dmg",
            "AllowedUpdateDownloadHosts": ["github.com"],
            "MaxImportFileSizeBytes": 123,
            "HistorySearchDebounceNanoseconds": 456,
        ])
        let memberwiseConfig = AppConfig(
            supportedExtensions: ["wav"],
            defaultModelID: "tiny",
            defaultLanguageID: "en",
            modelsDirectoryName: "CustomModels",
            models: [model],
            languages: [language],
            updateCheckEnabled: true,
            expectedGitHubRepository: "T3pp31/Transnote",
            githubReleasesAPIURL: apiURL,
            updateDownloadFallbackURL: downloadURL,
            updateDMGAssetName: "Transnote.dmg",
            allowedUpdateDownloadHosts: ["github.com"],
            maxImportFileSizeBytes: 123,
            historySearchDebounceNanoseconds: 456
        )

        XCTAssertEqual(dictionaryConfig.supportedExtensions, memberwiseConfig.supportedExtensions)
        XCTAssertEqual(dictionaryConfig.defaultModelID, memberwiseConfig.defaultModelID)
        XCTAssertEqual(dictionaryConfig.defaultLanguageID, memberwiseConfig.defaultLanguageID)
        XCTAssertEqual(dictionaryConfig.modelsDirectoryName, memberwiseConfig.modelsDirectoryName)
        XCTAssertEqual(dictionaryConfig.models, memberwiseConfig.models)
        XCTAssertEqual(dictionaryConfig.languages, memberwiseConfig.languages)
        XCTAssertEqual(dictionaryConfig.updateCheckEnabled, memberwiseConfig.updateCheckEnabled)
        XCTAssertEqual(dictionaryConfig.expectedGitHubRepository, memberwiseConfig.expectedGitHubRepository)
        XCTAssertEqual(dictionaryConfig.githubReleasesAPIURL, memberwiseConfig.githubReleasesAPIURL)
        XCTAssertEqual(dictionaryConfig.updateDownloadFallbackURL, memberwiseConfig.updateDownloadFallbackURL)
        XCTAssertEqual(dictionaryConfig.updateDMGAssetName, memberwiseConfig.updateDMGAssetName)
        XCTAssertEqual(dictionaryConfig.allowedUpdateDownloadHosts, memberwiseConfig.allowedUpdateDownloadHosts)
        XCTAssertEqual(dictionaryConfig.maxImportFileSizeBytes, memberwiseConfig.maxImportFileSizeBytes)
        XCTAssertEqual(
            dictionaryConfig.historySearchDebounceNanoseconds, memberwiseConfig.historySearchDebounceNanoseconds)
    }

    func testMaxImportFileSizeFallsBackWhenMissingAndRejectsNonPositiveValues() {
        let missing = AppConfig(dictionary: [:])
        XCTAssertEqual(missing.maxImportFileSizeBytes, AppConfig.defaultMaxImportFileSizeBytes)
        XCTAssertFalse(missing.validationErrors.contains("MaxImportFileSizeBytes must be positive"))

        let positive = AppConfig(dictionary: ["MaxImportFileSizeBytes": 1])
        XCTAssertEqual(positive.maxImportFileSizeBytes, 1)
        XCTAssertFalse(positive.validationErrors.contains("MaxImportFileSizeBytes must be positive"))

        for invalidValue in [0, -1] {
            let config = AppConfig(dictionary: ["MaxImportFileSizeBytes": invalidValue])
            XCTAssertEqual(config.maxImportFileSizeBytes, Int64(invalidValue))
            XCTAssertTrue(config.validationErrors.contains("MaxImportFileSizeBytes must be positive"))
        }
    }

    func testAppConfigDictionaryInitUsesSharedDefaultsAndClampsDebounce() {
        let config = AppConfig(dictionary: [
            "HistorySearchDebounceNanoseconds": -1
        ])

        XCTAssertEqual(config.modelsDirectoryName, AppConfig.defaultModelsDirectoryName)
        XCTAssertEqual(config.historySearchDebounceNanoseconds, 0)
    }

    @MainActor
    func testRecommendedModelFallsBackWhenRecommendedIDIsNotConfigured() {
        // 推奨ID（実行環境依存）がモデル一覧にない構成でも nil にしない。
        let config = AppConfig(
            supportedExtensions: ["wav"],
            defaultModelID: "custom-default",
            defaultLanguageID: "en",
            modelsDirectoryName: "Models",
            models: [
                // 先頭以外に既定モデルを置き、先頭へのフォールバックと区別する。
                ModelOption(id: "custom-other", displayName: "Other", whisperKitModelName: "custom-other"),
                ModelOption(id: "custom-default", displayName: "Default", whisperKitModelName: "custom-default"),
            ],
            languages: [LanguageOption(id: "en", displayName: "English")],
            updateCheckEnabled: true,
            expectedGitHubRepository: "T3pp31/Transnote",
            githubReleasesAPIURL: URL(string: "https://api.github.com/repos/T3pp31/Transnote/releases/latest")!,
            updateDownloadFallbackURL: URL(string: "https://github.com/T3pp31/Transnote")!,
            updateDMGAssetName: "Transnote.dmg",
            allowedUpdateDownloadHosts: ["github.com", "objects.githubusercontent.com"],
            maxImportFileSizeBytes: 524_288_000
        )
        let suiteName = "RecommendedModelTests.\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }
        let settings = AppSettings(config: config, defaults: defaults)

        XCTAssertEqual(settings.recommendedModel?.id, "custom-default")
    }

    func testRecommendedModelIDThresholdsAtMemoryAndProcessorBoundaries() {
        XCTAssertEqual(AppSettings.recommendedModelID(memoryGB: 7, processorCount: 8), "tiny")
        XCTAssertEqual(AppSettings.recommendedModelID(memoryGB: 7.99, processorCount: 11), "tiny")
        XCTAssertEqual(AppSettings.recommendedModelID(memoryGB: 8, processorCount: 8), "base")
        XCTAssertEqual(AppSettings.recommendedModelID(memoryGB: 15, processorCount: 11), "base")
        XCTAssertEqual(AppSettings.recommendedModelID(memoryGB: 15.99, processorCount: 11), "base")
        XCTAssertEqual(AppSettings.recommendedModelID(memoryGB: 16, processorCount: 4), "small")
        XCTAssertEqual(AppSettings.recommendedModelID(memoryGB: 7, processorCount: 12), "small")
        XCTAssertEqual(AppSettings.recommendedModelID(memoryGB: 8, processorCount: 12), "small")
        XCTAssertEqual(AppSettings.recommendedModelID(memoryGB: 15, processorCount: 12), "small")
    }

    @MainActor
    func testRecommendedModelResolvesDeterministicallyAndFallsBackInOrder() throws {
        let suiteName = "RecommendedModelDeterministicTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let allModels = [
            ModelOption(id: "tiny", displayName: "Tiny", whisperKitModelName: "tiny"),
            ModelOption(id: "base", displayName: "Base", whisperKitModelName: "base"),
            ModelOption(id: "small", displayName: "Small", whisperKitModelName: "small"),
        ]
        func makeConfig(models: [ModelOption], defaultModelID: String) -> AppConfig {
            AppConfig(
                supportedExtensions: ["wav"],
                defaultModelID: defaultModelID,
                defaultLanguageID: "en",
                modelsDirectoryName: "Models",
                models: models,
                languages: [LanguageOption(id: "en", displayName: "English")],
                updateCheckEnabled: false,
                expectedGitHubRepository: "T3pp31/Transnote",
                githubReleasesAPIURL: URL(string: "https://api.github.com/repos/T3pp31/Transnote/releases/latest")!,
                updateDownloadFallbackURL: URL(string: "https://github.com/T3pp31/Transnote")!,
                updateDMGAssetName: "Transnote.dmg",
                allowedUpdateDownloadHosts: ["github.com", "objects.githubusercontent.com"],
                maxImportFileSizeBytes: 524_288_000
            )
        }

        let lowSpec = AppSettings(
            config: makeConfig(models: allModels, defaultModelID: "base"),
            defaults: defaults,
            physicalMemoryGBProvider: { 7 },
            processorCountProvider: { 11 }
        )
        XCTAssertEqual(lowSpec.recommendedModelID, "tiny")
        XCTAssertEqual(lowSpec.recommendedModel?.id, "tiny")

        let midSpec = AppSettings(
            config: makeConfig(models: allModels, defaultModelID: "tiny"),
            defaults: defaults,
            physicalMemoryGBProvider: { 8 },
            processorCountProvider: { 11 }
        )
        XCTAssertEqual(midSpec.recommendedModelID, "base")
        XCTAssertEqual(midSpec.recommendedModel?.id, "base")

        let highCoreSpec = AppSettings(
            config: makeConfig(models: allModels, defaultModelID: "tiny"),
            defaults: defaults,
            physicalMemoryGBProvider: { 7 },
            processorCountProvider: { 12 }
        )
        XCTAssertEqual(highCoreSpec.recommendedModelID, "small")
        XCTAssertEqual(highCoreSpec.recommendedModel?.id, "small")

        // 推奨 ID が欠落している場合はインスタンスの defaultModelID へフォールバック。
        let fallbackToDefault = AppSettings(
            config: makeConfig(
                models: [
                    ModelOption(id: "tiny", displayName: "Tiny", whisperKitModelName: "tiny"),
                    ModelOption(id: "base", displayName: "Base", whisperKitModelName: "base"),
                ],
                defaultModelID: "base"
            ),
            defaults: defaults,
            physicalMemoryGBProvider: { 16 },
            processorCountProvider: { 12 }
        )
        XCTAssertEqual(fallbackToDefault.recommendedModelID, "small")
        XCTAssertEqual(fallbackToDefault.recommendedModel?.id, "base")

        // 推奨 ID・defaultModelID の双方が欠落している場合は先頭モデルへフォールバック。
        let fallbackToFirst = AppSettings(
            config: makeConfig(
                models: [
                    ModelOption(id: "first-only", displayName: "First", whisperKitModelName: "first-only"),
                    ModelOption(id: "second", displayName: "Second", whisperKitModelName: "second"),
                ],
                defaultModelID: "missing-default"
            ),
            defaults: defaults,
            physicalMemoryGBProvider: { 16 },
            processorCountProvider: { 12 }
        )
        XCTAssertEqual(fallbackToFirst.recommendedModel?.id, "first-only")

        // モデル一覧が空の場合は nil を返す。
        let emptyModels = AppSettings(
            config: makeConfig(models: [], defaultModelID: "base"),
            defaults: defaults,
            physicalMemoryGBProvider: { 16 },
            processorCountProvider: { 12 }
        )
        XCTAssertNil(emptyModels.recommendedModel)
    }

    @MainActor
    func testAppSettingsPersistsAndRestoresSelectionInIsolatedSuite() throws {
        let suiteName = "AppSettingsPersistRoundTripTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let config = AppConfig()
        XCTAssertFalse(config.models.isEmpty)
        XCTAssertFalse(config.languages.isEmpty)

        // 無効な保存値がある場合は既定値へフォールバックする
        defaults.set("nonexistent-model", forKey: "selectedModelID")
        defaults.set("nonexistent-language", forKey: "selectedLanguageID")
        let initial = AppSettings(config: config, defaults: defaults)
        XCTAssertEqual(initial.selectedModelID, config.defaultModelID)
        XCTAssertEqual(initial.selectedLanguageID, config.defaultLanguageID)
        XCTAssertNotNil(initial.selectedModel)
        XCTAssertNotNil(initial.selectedLanguage)

        // 別の有効値を選択して保存し、新インスタンスで復元できることを確認する
        let targetModel = try XCTUnwrap(config.models.last)
        let targetLanguage = try XCTUnwrap(config.languages.last)
        initial.selectedModelID = targetModel.id
        initial.selectedLanguageID = targetLanguage.id
        initial.persist()

        let restored = AppSettings(config: config, defaults: defaults)
        XCTAssertEqual(restored.selectedModelID, targetModel.id)
        XCTAssertEqual(restored.selectedLanguageID, targetLanguage.id)
        XCTAssertEqual(restored.selectedModel, targetModel)
        XCTAssertEqual(restored.selectedLanguage, targetLanguage)
    }

    @MainActor
    func testAppSettingsProtocolPersistsUpdateAndExportPreferences() throws {
        let suiteName = "AppSettingsPreferencesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let config = AppConfig()
        let settings: any AppSettingsProviding = AppSettings(config: config, defaults: defaults)
        XCTAssertEqual(settings.updateCheckEnabled, config.updateCheckEnabled)
        XCTAssertEqual(settings.defaultExportFormat, .txt)

        for enabled in [false, true] {
            for format in ExportFormat.allCases {
                settings.updateCheckEnabled = enabled
                settings.defaultExportFormat = format
                settings.persist()

                let restored: any AppSettingsProviding = AppSettings(config: config, defaults: defaults)
                XCTAssertEqual(restored.updateCheckEnabled, enabled)
                XCTAssertEqual(restored.defaultExportFormat, format)
                XCTAssertEqual(defaults.object(forKey: "updateCheckEnabled") as? Bool, enabled)
                XCTAssertEqual(defaults.string(forKey: "defaultExportFormat"), format.rawValue)
            }
        }
    }

    @MainActor
    func testAppSettingsProtocolFallsBackForUnknownExportFormat() throws {
        let suiteName = "AppSettingsInvalidPreferencesTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }
        defaults.set("unsupported-format", forKey: "defaultExportFormat")
        defaults.set(false, forKey: "updateCheckEnabled")

        let settings: any AppSettingsProviding = AppSettings(defaults: defaults)
        XCTAssertEqual(settings.defaultExportFormat, .txt)
        XCTAssertFalse(settings.updateCheckEnabled)
    }

    @MainActor
    func testAppSettingsSelectionFallbackPriority() throws {
        let suiteName = "AppSettingsSelectionTests.\(UUID().uuidString)"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suiteName))
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let models = [
            ModelOption(id: "tiny", displayName: "Tiny", whisperKitModelName: "tiny"),
            ModelOption(id: "base", displayName: "Base", whisperKitModelName: "base"),
            ModelOption(id: "small", displayName: "Small", whisperKitModelName: "small"),
        ]
        // 先頭は既定言語 auto とは異なる値にし、配列順でのフォールバックを検証する。
        let languages = [
            LanguageOption(id: "ja", displayName: "Japanese"),
            LanguageOption(id: "auto", displayName: "Auto"),
            LanguageOption(id: "en", displayName: "English"),
        ]
        let defaultCases: [(model: String, language: String, fallbackModel: String, fallbackLanguage: String)] = [
            ("base", "auto", "base", "auto"),
            ("large-v3", "fr", "tiny", "ja"),
            ("", "", "tiny", "ja"),
        ]
        let savedModelIDs: [String?] = [nil, "removed-model", "small"]
        let savedLanguageIDs: [String?] = [nil, "removed-language", "en"]

        for defaultCase in defaultCases {
            let config = AppConfig(
                supportedExtensions: ["wav"],
                defaultModelID: defaultCase.model,
                defaultLanguageID: defaultCase.language,
                modelsDirectoryName: "Models",
                models: models,
                languages: languages,
                updateCheckEnabled: true,
                expectedGitHubRepository: "T3pp31/Transnote",
                githubReleasesAPIURL: URL(string: "https://api.github.com/repos/T3pp31/Transnote/releases/latest")!,
                updateDownloadFallbackURL: URL(string: "https://github.com/T3pp31/Transnote")!,
                updateDMGAssetName: "Transnote.dmg",
                allowedUpdateDownloadHosts: ["github.com", "objects.githubusercontent.com"],
                maxImportFileSizeBytes: 524_288_000
            )

            for savedModelID in savedModelIDs {
                for savedLanguageID in savedLanguageIDs {
                    defaults.set(savedModelID, forKey: "selectedModelID")
                    defaults.set(savedLanguageID, forKey: "selectedLanguageID")
                    let settings = AppSettings(config: config, defaults: defaults)
                    let expectedModelID = savedModelID == "small" ? "small" : defaultCase.fallbackModel
                    let expectedLanguageID = savedLanguageID == "en" ? "en" : defaultCase.fallbackLanguage
                    let context =
                        "defaults=\(defaultCase.model)/\(defaultCase.language), "
                        + "saved=\(savedModelID ?? "nil")/\(savedLanguageID ?? "nil")"

                    XCTAssertEqual(settings.selectedModelID, expectedModelID, context)
                    XCTAssertEqual(settings.selectedLanguageID, expectedLanguageID, context)
                    XCTAssertEqual(settings.selectedModel, models.first { $0.id == expectedModelID }, context)
                    XCTAssertEqual(settings.selectedLanguage, languages.first { $0.id == expectedLanguageID }, context)
                }
            }
        }
    }
}
