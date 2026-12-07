import XCTest
@testable import LocalTranscriber

final class TranscriptModelTests: XCTestCase {
    func testTranscriptCodableRoundTrip() throws {
        let original = Transcript(
            id: UUID(uuidString: "A1B2C3D4-E5F6-7890-ABCD-EF1234567890")!,
            sourceFileName: "sample.wav",
            language: "en",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            fullText: "Hello world",
            segments: [
                TranscriptSegment(
                    id: UUID(uuidString: "B2C3D4E5-F6A7-8901-BCDE-F12345678901")!,
                    startTime: 0.0,
                    endTime: 1.2,
                    text: "Hello"
                ),
                TranscriptSegment(
                    id: UUID(uuidString: "C3D4E5F6-A7B8-9012-CDEF-123456789012")!,
                    startTime: 1.2,
                    endTime: 2.4,
                    text: "world"
                )
            ]
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(original)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(Transcript.self, from: data)

        XCTAssertEqual(decoded.id, original.id)
        XCTAssertEqual(decoded.sourceFileName, original.sourceFileName)
        XCTAssertEqual(decoded.language, original.language)
        XCTAssertEqual(decoded.fullText, original.fullText)
        guard decoded.segments.count == original.segments.count else {
            return XCTFail("segments count mismatch: \(decoded.segments.count)")
        }
        XCTAssertEqual(decoded.segments[0].text, "Hello")
        XCTAssertEqual(decoded.segments[1].endTime, 2.4)
    }

    func testTranscriptSegmentIdentifiable() throws {
        let first = TranscriptSegment(startTime: 0, endTime: 1, text: "first")
        let second = TranscriptSegment(startTime: 1, endTime: 2, text: "second")
        XCTAssertNotEqual(first.id, second.id)

        let data = try JSONEncoder().encode([first, second])
        let decoded = try JSONDecoder().decode([TranscriptSegment].self, from: data)
        XCTAssertEqual(decoded.map(\.id), [first.id, second.id])
    }

    func testTranscriptSegmentTimestampFormatting() {
        let segment = TranscriptSegment(startTime: 3_723.456, endTime: 3_724, text: "test")

        XCTAssertEqual(segment.formattedStartTime, "01:02:03.456")
        XCTAssertEqual(segment.accessibilityStartTimestamp, "1時間2分3秒")
    }

    func testTranscriptSegmentTimestampFormattingClampsInvalidValues() {
        let invalidValues: [TimeInterval] = [
            .nan,
            .infinity,
            -.infinity,
            -1,
            Double(Int.max) / 1000 + 1
        ]

        for value in invalidValues {
            let segment = TranscriptSegment(startTime: value, endTime: value + 1, text: "test")

            XCTAssertFalse(segment.formattedStartTime.isEmpty)
            XCTAssertFalse(segment.accessibilityStartTimestamp.isEmpty)
        }
    }

    func testTranscriptSegmentTimestampFormattingClampsNonFiniteValuesToZero() {
        let invalidValues: [TimeInterval] = [.nan, .infinity, -.infinity, -1]

        for value in invalidValues {
            let segment = TranscriptSegment(startTime: value, endTime: 1, text: "test")

            XCTAssertEqual(segment.formattedStartTime, "00:00:00.000")
            XCTAssertEqual(segment.accessibilityStartTimestamp, "0秒")
        }
    }

    func testExportFormatFileExtensions() {
        XCTAssertEqual(ExportFormat.markdown.fileExtension, "md")
        XCTAssertEqual(ExportFormat.srt.fileExtension, "srt")
        XCTAssertEqual(ExportFormat.vtt.fileExtension, "vtt")
    }

    func testAppDirectoriesDirectorySizeSumsRegularFiles() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let nested = root.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let first = root.appendingPathComponent("first.bin")
        let second = nested.appendingPathComponent("second.bin")
        XCTAssertTrue(FileManager.default.createFile(atPath: first.path, contents: Data(repeating: 1, count: 12)))
        XCTAssertTrue(FileManager.default.createFile(atPath: second.path, contents: Data(repeating: 2, count: 8)))
        try FileManager.default.createSymbolicLink(
            at: root.appendingPathComponent("linked.bin"), withDestinationURL: first
        )

        XCTAssertEqual(AppDirectories.directorySize(of: root), 20)
    }

    func testAppDirectoriesDirectorySizeIncludesDotFilesAndHiddenDescendants() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let nested = root.appendingPathComponent("nested", isDirectory: true)
        let hiddenNested = root.appendingPathComponent(".cache/deeper", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: hiddenNested, withIntermediateDirectories: true)

        let files = [
            (root.appendingPathComponent("visible.bin"), 5),
            (root.appendingPathComponent(".hidden.bin"), 7),
            (nested.appendingPathComponent(".hidden.bin"), 11),
            (hiddenNested.appendingPathComponent("payload.bin"), 13)
        ]
        for (url, size) in files {
            try Data(repeating: 1, count: size).write(to: url)
        }

        XCTAssertEqual(AppDirectories.directorySize(of: root), 36)
    }

    func testAppDirectoriesDirectorySizeIncludesHiddenAttributeFilesAndDirectories() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let hiddenDirectory = root.appendingPathComponent("cache", isDirectory: true)
        try FileManager.default.createDirectory(at: hiddenDirectory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        let hiddenFile = root.appendingPathComponent("hidden.bin")
        try Data(repeating: 1, count: 9).write(to: hiddenFile)
        try Data(repeating: 2, count: 15).write(to: hiddenDirectory.appendingPathComponent("payload.bin"))

        // ドット名ではなく、macOS の隠し属性を持つエントリも集計する。
        var values = URLResourceValues()
        values.isHidden = true
        for var url in [hiddenFile, hiddenDirectory] {
            try url.setResourceValues(values)
            XCTAssertEqual(try url.resourceValues(forKeys: [.isHiddenKey]).isHidden, true)
        }

        XCTAssertEqual(AppDirectories.directorySize(of: root), 24)
    }

    func testAppDirectoriesDirectorySizeReturnsZeroForEmptyAndMissingDirectories() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        XCTAssertEqual(AppDirectories.directorySize(of: root), 0)
        XCTAssertEqual(AppDirectories.directorySize(of: root.appendingPathComponent("missing", isDirectory: true)), 0)
    }

    func testAppDirectoriesClearDirectoryReturnsResultAndPreservesDirectory() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        FileManager.default.createFile(atPath: root.appendingPathComponent("file.bin").path, contents: Data("x".utf8))
        FileManager.default.createFile(atPath: root.appendingPathComponent(".hidden").path, contents: Data("x".utf8))

        XCTAssertTrue(AppDirectories.clearDirectory(root))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path))
        XCTAssertEqual(AppDirectories.directorySize(of: root), 0)
        XCTAssertFalse(AppDirectories.clearDirectory(
            FileManager.default.temporaryDirectory
                .appendingPathComponent(UUID().uuidString, isDirectory: true)
        ))

        defer { try? FileManager.default.removeItem(at: root) }
    }

    func testCleanupTransientAudioDataRemovesAudioChunksAndPreservesDirectory() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }

        XCTAssertTrue(AppDirectories.cleanupTransientAudioData(directory: root))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path))

        let nested = root.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data("audio".utf8).write(to: root.appendingPathComponent("chunk-test-0.m4a"))
        try Data("nested audio".utf8).write(to: nested.appendingPathComponent("chunk-test-1.m4a"))

        XCTAssertTrue(AppDirectories.cleanupTransientAudioData(directory: root))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path))
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: root.path), [])
    }

    func testCleanupLegacyCheckpointDataRemovesContentsAndDirectory() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }

        try Data("checkpoint text".utf8).write(to: root.appendingPathComponent("\(UUID().uuidString).json"))
        try Data("audio".utf8).write(to: root.appendingPathComponent("chunk-test-0.m4a"))

        XCTAssertTrue(AppDirectories.cleanupLegacyCheckpointData(directory: root))
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.path))
        XCTAssertTrue(AppDirectories.cleanupLegacyCheckpointData(directory: root))
    }

    func testCleanupTransientAudioDataReturnsFalseWhenDirectoryPathIsFile() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString)
        try Data("not a directory".utf8).write(to: root)
        defer { try? FileManager.default.removeItem(at: root) }

        XCTAssertFalse(AppDirectories.cleanupTransientAudioData(directory: root))
        XCTAssertTrue(FileManager.default.fileExists(atPath: root.path))
    }

    func testTransientAndLegacyCleanupDoNotTraverseRootSymlinks() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let target = root.appendingPathComponent("target", isDirectory: true)
        let transientLink = root.appendingPathComponent("transient", isDirectory: true)
        let legacyLink = root.appendingPathComponent("legacy", isDirectory: true)
        try fileManager.createDirectory(at: target, withIntermediateDirectories: true)
        defer { try? fileManager.removeItem(at: root) }

        let targetFile = target.appendingPathComponent("keep.bin")
        try Data("keep".utf8).write(to: targetFile)
        try fileManager.createSymbolicLink(at: transientLink, withDestinationURL: target)
        try fileManager.createSymbolicLink(at: legacyLink, withDestinationURL: target)

        XCTAssertTrue(AppDirectories.cleanupTransientAudioData(directory: transientLink))
        XCTAssertTrue(AppDirectories.cleanupLegacyCheckpointData(directory: legacyLink))

        XCTAssertTrue(fileManager.fileExists(atPath: targetFile.path))
        XCTAssertTrue(fileManager.fileExists(atPath: transientLink.path))
        XCTAssertFalse(fileManager.fileExists(atPath: legacyLink.path))
        XCTAssertEqual(try fileManager.contentsOfDirectory(atPath: transientLink.path), [])
        XCTAssertEqual(
            try transientLink.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink,
            false
        )
    }

    func testCleanupTransientAudioDataPropagatesEntryRemovalFailure() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let lockedFile = root.appendingPathComponent("locked.m4a")
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            try? fileManager.setAttributes([.immutable: false], ofItemAtPath: lockedFile.path)
            try? fileManager.removeItem(at: root)
        }

        try Data("locked".utf8).write(to: lockedFile)
        try fileManager.setAttributes([.immutable: true], ofItemAtPath: lockedFile.path)

        XCTAssertFalse(AppDirectories.cleanupTransientAudioData(directory: root))
        XCTAssertTrue(fileManager.fileExists(atPath: lockedFile.path))
    }

    func testAppDirectoriesClearDirectoryReturnsFalseWhenRemovingEntryFails() throws {
        let fileManager = FileManager.default
        let root = fileManager.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let lockedFile = root.appendingPathComponent("locked.bin")
        try fileManager.createDirectory(at: root, withIntermediateDirectories: true)
        defer {
            do {
                if fileManager.fileExists(atPath: lockedFile.path) {
                    try fileManager.setAttributes([.immutable: false], ofItemAtPath: lockedFile.path)
                }
                try fileManager.removeItem(at: root)
            } catch {
                XCTFail("一時ディレクトリの後片付けに失敗しました: \(error)")
            }
        }

        let content = Data("locked".utf8)
        try content.write(to: lockedFile)
        // macOS のロック属性で、一覧取得は成功してもエントリの削除だけが失敗する状態を作る。
        try fileManager.setAttributes([.immutable: true], ofItemAtPath: lockedFile.path)
        XCTAssertEqual(try fileManager.contentsOfDirectory(atPath: root.path), ["locked.bin"])
        XCTAssertThrowsError(try fileManager.removeItem(at: lockedFile))

        XCTAssertFalse(AppDirectories.clearDirectory(root))
        XCTAssertTrue(fileManager.fileExists(atPath: root.path))
        XCTAssertEqual(try Data(contentsOf: lockedFile), content)
    }

    func testTranscriptRejectsUnsupportedSchemaVersion() throws {
        let json = """
        {
          "id": "\(UUID().uuidString)",
          "sourceFileName": "sample.wav",
          "createdAt": "2026-01-01T00:00:00Z",
          "fullText": "hello",
          "segments": [],
          "schemaVersion": 999
        }
        """
        let data = try XCTUnwrap(json.data(using: .utf8))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertThrowsError(try decoder.decode(Transcript.self, from: data))
    }
    // MARK: - AppConfig / AppSettings (#245)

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
            "Models": RecommendedModelID.allCases.map { modelEntry($0.rawValue) }
        ])
        XCTAssertFalse(completeConfig.validationErrors.contains { $0.hasPrefix("recommended model ID") })

        let missingSmallConfig = AppConfig(dictionary: [
            "DefaultModelID": "base",
            "Models": [modelEntry("tiny"), modelEntry("base")]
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
            ("large-v3-turbo", "Large v3 Turbo", "large-v3-v20240930_turbo")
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
            ModelOption(id: "small", displayName: "Small", whisperKitModelName: "small")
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
                    ModelOption(id: "base", displayName: "Base", whisperKitModelName: "base")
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
                    ModelOption(id: "second", displayName: "Second", whisperKitModelName: "second")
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

    func testHistoryStoreIsolatesTemporaryRecoveryRoot() throws {
        let historyRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let tempRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer {
            try? FileManager.default.removeItem(at: historyRoot)
            try? FileManager.default.removeItem(at: tempRoot)
        }
        let store = HistoryStore(historyRoot: historyRoot, temporaryRoot: tempRoot)
        let transcript = Transcript(sourceFileName: "isolated.wav", fullText: "recovery content")

        try store.saveWithTemporary(transcript)

        let recoveryFile = tempRoot.appendingPathComponent("recovery.json")
        XCTAssertTrue(FileManager.default.fileExists(atPath: recoveryFile.path))
        XCTAssertEqual(store.loadTemporary()?.id, transcript.id)
        XCTAssertEqual(store.loadTemporary()?.fullText, "recovery content")

        store.clearTemporary()
        XCTAssertFalse(FileManager.default.fileExists(atPath: recoveryFile.path))
        XCTAssertNil(store.loadTemporary())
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
            ModelOption(id: "small", displayName: "Small", whisperKitModelName: "small")
        ]
        // 先頭は既定言語 auto とは異なる値にし、配列順でのフォールバックを検証する。
        let languages = [
            LanguageOption(id: "ja", displayName: "Japanese"),
            LanguageOption(id: "auto", displayName: "Auto"),
            LanguageOption(id: "en", displayName: "English")
        ]
        let defaultCases: [(model: String, language: String, fallbackModel: String, fallbackLanguage: String)] = [
            ("base", "auto", "base", "auto"),
            ("large-v3", "fr", "tiny", "ja"),
            ("", "", "tiny", "ja")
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
                    let context = "defaults=\(defaultCase.model)/\(defaultCase.language), "
                        + "saved=\(savedModelID ?? "nil")/\(savedLanguageID ?? "nil")"

                    XCTAssertEqual(settings.selectedModelID, expectedModelID, context)
                    XCTAssertEqual(settings.selectedLanguageID, expectedLanguageID, context)
                    XCTAssertEqual(settings.selectedModel, models.first { $0.id == expectedModelID }, context)
                    XCTAssertEqual(settings.selectedLanguage, languages.first { $0.id == expectedLanguageID }, context)
                }
            }
        }
    }

    // MARK: - History store (#213)

    func testHistoryStoreSaveAndRecent() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = HistoryStore(historyRoot: root)

        let transcript = Transcript(
            sourceFileName: "meeting.wav",
            language: "ja",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            fullText: "こんにちは",
            segments: [TranscriptSegment(startTime: 0, endTime: 1, text: "こんにちは")]
        )

        try store.save(transcript)
        let recent = store.recent()

        XCTAssertEqual(recent.count, 1)
        XCTAssertEqual(recent.first?.sourceFileName, "meeting.wav")
        XCTAssertEqual(recent.first?.fullText, "こんにちは")
    }

    func testHistoryStoreRecentReadsOnlyRequestedPayloads() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = HistoryStore(historyRoot: root)
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let transcripts = (0..<80).map { index in
            Transcript(
                sourceFileName: "meeting-\(index).wav",
                createdAt: baseDate.addingTimeInterval(Double(index)),
                fullText: String(repeating: "long transcript ", count: 256),
                segments: (0..<32).map { TranscriptSegment(startTime: Double($0), endTime: Double($0 + 1), text: "segment") }
            )
        }
        // 通常の保存では全ファイルの更新日時が作成日時より新しくなる。
        for transcript in transcripts {
            try writer.save(transcript)
        }

        let probe = HistoryTranscriptReadProbe()
        // 別インスタンスでも、保存済みメタデータだけで上位候補を選べる。
        let reader = HistoryStore(historyRoot: root, readTranscriptData: { try probe.read($0) })
        let recent = reader.recent(limit: 3)
        XCTAssertEqual(recent.map(\.id), transcripts.suffix(3).reversed().map(\.id))
        XCTAssertEqual(recent.first?.segments.count, 32)
        XCTAssertEqual(probe.urls.count, 3)
        XCTAssertTrue(reader.recent(limit: 0).isEmpty)
        XCTAssertTrue(reader.recent(limit: -1).isEmpty)
        XCTAssertEqual(probe.urls.count, 3)

        probe.reset()
        XCTAssertEqual(reader.search(query: "", limit: 2).map(\.id), transcripts.suffix(2).reversed().map(\.id))
        XCTAssertEqual(probe.urls.count, 2)

        var edited = try XCTUnwrap(transcripts.last)
        edited.fullText = "edited text"
        try writer.save(edited)
        probe.reset()
        XCTAssertEqual(reader.recent(limit: 1).first?.fullText, "edited text")
        XCTAssertEqual(probe.urls.count, 1)
    }

    func testHistoryStoreRecentOrdersByCreationDateWithOlderModificationDates() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = HistoryStore(historyRoot: root)
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let transcripts = (0..<3).map {
            Transcript(sourceFileName: "meeting-\($0).wav", createdAt: baseDate.addingTimeInterval(Double($0)))
        }
        for (index, transcript) in transcripts.enumerated() {
            try store.save(transcript)
            // 作成日時の逆順、かつ全ての作成日時より古い更新日時にする。
            try FileManager.default.setAttributes(
                [.modificationDate: baseDate.addingTimeInterval(-Double(index + 1))],
                ofItemAtPath: historyURL(for: transcript, in: root).path
            )
        }

        XCTAssertEqual(store.recent(limit: 1).map(\.id), [transcripts[2].id])
        XCTAssertEqual(store.recent(limit: 2).map(\.id), [transcripts[2].id, transcripts[1].id])
    }

    func testHistoryStoreRecentRebuildsMissingAndBrokenMetadataForLegacyFiles() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        let nested = root.appendingPathComponent("nested", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let older = Transcript(sourceFileName: "older.wav", createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        let newer = Transcript(sourceFileName: "newer.wav", createdAt: older.createdAt.addingTimeInterval(100))
        try writeHistoryTranscript(older, at: historyURL(for: older, in: nested))
        let newerURL = historyURL(for: newer, in: root)
        try writeHistoryTranscript(newer, at: newerURL)
        let newerPath = historyFilePath(newerURL)

        let probe = HistoryTranscriptReadProbe()
        let reader = HistoryStore(historyRoot: root, readTranscriptData: { try probe.read($0) })
        XCTAssertEqual(reader.recent(limit: 1).map(\.id), [newer.id])
        XCTAssertEqual(probe.urls.count, 3, "旧履歴2件の移行と上位1件の読み込み")
        probe.reset()
        XCTAssertEqual(reader.recent(limit: 1).map(\.id), [newer.id])
        XCTAssertEqual(probe.urls.map(historyFilePath), [newerPath])

        let metadataURL = recentMetadataURL(for: newerURL)
        for brokenMetadata in [false, true] {
            if brokenMetadata {
                try Data("invalid metadata".utf8).write(to: metadataURL)
            } else {
                try FileManager.default.removeItem(at: metadataURL)
            }
            probe.reset()
            XCTAssertEqual(reader.recent(limit: 1).map(\.id), [newer.id])
            XCTAssertEqual(probe.urls.map(historyFilePath), [newerPath, newerPath])
            probe.reset()
            XCTAssertEqual(reader.recent(limit: 1).map(\.id), [newer.id])
            XCTAssertEqual(probe.urls.map(historyFilePath), [newerPath])
        }
    }

    func testHistoryStoreRecentInvalidatesMetadataForAtomicReplacementAndCorruption() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = HistoryStore(historyRoot: root)
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let older = Transcript(sourceFileName: "older.wav", createdAt: baseDate, fullText: "old")
        let newer = Transcript(sourceFileName: "newer.wav", createdAt: baseDate.addingTimeInterval(100))
        try store.save(older)
        try store.save(newer)
        let url = historyURL(for: older, in: root)
        let previousAttributes = try FileManager.default.attributesOfItem(atPath: url.path)
        let replacement = Transcript(
            id: older.id, sourceFileName: older.sourceFileName,
            createdAt: baseDate.addingTimeInterval(200), fullText: "new"
        )
        try writeHistoryTranscript(replacement, at: url)
        // サイズ・更新日時が同じでも、atomic 置換のファイル番号で無効化する。
        try FileManager.default.setAttributes(
            [.modificationDate: try XCTUnwrap(previousAttributes[.modificationDate])], ofItemAtPath: url.path
        )
        let attributes = try FileManager.default.attributesOfItem(atPath: url.path)
        XCTAssertEqual(attributes[.size] as? NSNumber, previousAttributes[.size] as? NSNumber)
        XCTAssertNotEqual(attributes[.systemFileNumber] as? NSNumber, previousAttributes[.systemFileNumber] as? NSNumber)
        XCTAssertEqual(store.recent(limit: 1).first?.fullText, "new")

        try Data("invalid transcript".utf8).write(to: url)
        XCTAssertEqual(store.recent(limit: 1).map(\.id), [newer.id])
    }

    func testHistoryStoreRecentContinuesAfterUnreadableAndUnsupportedPayloads() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = HistoryStore(historyRoot: root)
        let older = Transcript(sourceFileName: "older.wav", createdAt: Date(timeIntervalSince1970: 1_700_000_000))
        let newer = Transcript(sourceFileName: "newer.wav", createdAt: older.createdAt.addingTimeInterval(100))
        try writer.save(older)
        try writer.save(newer)
        let unsupported = Transcript(
            sourceFileName: "unsupported.wav", createdAt: newer.createdAt.addingTimeInterval(100),
            schemaVersion: Transcript.currentSchemaVersion + 1
        )
        try writer.save(unsupported)
        // 列挙された URL と表記が違っても、同じファイルへの失敗注入を行う。
        let unavailableAlias = root.appendingPathComponent(".unavailable.json")
        try FileManager.default.createSymbolicLink(
            at: unavailableAlias, withDestinationURL: historyURL(for: newer, in: root)
        )
        let unavailablePath = historyFilePath(unavailableAlias)
        let reader = HistoryStore(historyRoot: root, readTranscriptData: { url in
            if historyFilePath(url) == unavailablePath { throw CocoaError(.fileReadNoPermission) }
            return try Data(contentsOf: url)
        })

        XCTAssertEqual(reader.recent(limit: 1).map(\.id), [older.id])
    }

    func testHistoryStoreMetadataWriteFailureDoesNotFailSavingOrReading() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let transcript = Transcript(sourceFileName: "meeting.wav", fullText: "hello")
        let metadataURL = recentMetadataURL(for: historyURL(for: transcript, in: root))
        // メタデータの保存先をディレクトリで塞ぐ（本文は保存可能）。
        try FileManager.default.createDirectory(at: metadataURL, withIntermediateDirectories: true)
        let blockerURL = metadataURL.appendingPathComponent("blocker")
        try Data("occupied".utf8).write(to: blockerURL)
        let store = HistoryStore(historyRoot: root)
        try store.save(transcript)
        XCTAssertEqual(store.recent(limit: 1).map(\.id), [transcript.id])
        XCTAssertEqual(store.recent(limit: 1).map(\.id), [transcript.id])
        XCTAssertTrue(FileManager.default.fileExists(atPath: blockerURL.path))
    }

    private func historyURL(for transcript: Transcript, in root: URL) -> URL {
        root.appendingPathComponent("\(transcript.id.uuidString).json")
    }

    private func recentMetadataURL(for url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).recent-v1.json")
    }

    private func writeHistoryTranscript(_ transcript: Transcript, at url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(transcript).write(to: url, options: .atomic)
    }

    func testHistoryStoreSearchLimitsByCreationDateInsteadOfModificationDate() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = HistoryStore(historyRoot: root)
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let older = Transcript(sourceFileName: "older.wav", createdAt: baseDate, fullText: "needle")
        let middle = Transcript(
            sourceFileName: "middle.wav", createdAt: baseDate.addingTimeInterval(100), fullText: "needle"
        )
        let newest = Transcript(
            sourceFileName: "newest.wav", createdAt: baseDate.addingTimeInterval(200), fullText: "needle"
        )

        // 古い履歴の再保存を模し、作成日時と逆順の更新日時を明示して走査順を固定する。
        for (transcript, offset) in [(older, 600.0), (middle, 500.0), (newest, 400.0)] {
            try store.save(transcript)
            try FileManager.default.setAttributes(
                [.modificationDate: baseDate.addingTimeInterval(offset)],
                ofItemAtPath: root.appendingPathComponent("\(transcript.id.uuidString).json").path
            )
        }

        XCTAssertEqual(store.search(query: "needle", limit: 1).map(\.id), [newest.id])
        XCTAssertEqual(store.search(query: "needle", limit: 2).map(\.id), [newest.id, middle.id])
        XCTAssertEqual(store.search(query: "needle", limit: 10).map(\.id), [newest.id, middle.id, older.id])
        XCTAssertEqual(store.search(query: "needle", limit: 2).map(\.id), store.recent(limit: 2).map(\.id))
    }

    func testHistoryStoreSearchMatchesTextAndFileNameAndSkipsInvalidJSON() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = HistoryStore(historyRoot: root)
        XCTAssertTrue(store.search(query: "needle").isEmpty)

        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        let textMatch = Transcript(sourceFileName: "meeting.wav", createdAt: baseDate, fullText: "A Needle appears")
        let fileNameMatch = Transcript(
            sourceFileName: "NEEDLE-recording.wav", createdAt: baseDate.addingTimeInterval(100), fullText: "other text"
        )
        let nonMatch = Transcript(
            sourceFileName: "unrelated.wav", createdAt: baseDate.addingTimeInterval(200), fullText: "other text"
        )
        for transcript in [textMatch, fileNameMatch, nonMatch] {
            try store.save(transcript)
        }
        try Data("not valid JSON".utf8).write(to: root.appendingPathComponent("broken.json"))

        XCTAssertEqual(store.search(query: "nEeDlE", limit: 10).map(\.id), [fileNameMatch.id, textMatch.id])
        XCTAssertEqual(store.search(query: "nEeDlE", limit: 1).map(\.id), [fileNameMatch.id])
        XCTAssertTrue(store.search(query: "absent").isEmpty)
        XCTAssertTrue(store.search(query: "needle", limit: 0).isEmpty)
        XCTAssertEqual(store.search(query: "", limit: 2).map(\.id), [nonMatch.id, fileNameMatch.id])
    }

    func testHistoryStoreSearchCachesUnchangedTranscriptsAndInvalidJSON() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = HistoryStore(historyRoot: root)
        let reads = HistorySearchReadRecorder()
        let store = HistoryStore(historyRoot: root, searchDataLoader: { try reads.load($0) })
        let older = Transcript(
            sourceFileName: "notes.wav", createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            fullText: String(repeating: "長い本文 ÄRGER Needle ", count: 1000)
        )
        let newer = Transcript(
            sourceFileName: "NEEDLE.wav", createdAt: older.createdAt.addingTimeInterval(100), fullText: "other text"
        )
        try writer.save(older)
        try writer.save(newer)
        try Data("broken JSON".utf8).write(to: root.appendingPathComponent("broken.json"))

        XCTAssertEqual(store.search(query: "needle", limit: 1).map(\.id), [newer.id])
        XCTAssertEqual(reads.total, 3)
        // limit が小さくても全候補を索引化し、別の検索語・件数でも再利用する。
        let copy = store
        XCTAssertEqual(copy.search(query: "NEEDLE", limit: 10).map(\.id), [newer.id, older.id])
        XCTAssertEqual(store.search(query: "ärger").map(\.id), [older.id])
        XCTAssertTrue(store.search(query: "absent").isEmpty)
        XCTAssertTrue(store.search(query: "needle", limit: 0).isEmpty)
        XCTAssertTrue(store.search(query: "needle", limit: -1).isEmpty)
        XCTAssertEqual(reads.total, 3, "Unchanged valid and invalid JSON must not be read or decoded again")
    }

    func testHistoryStoreSearchRefreshesExternalChangesAndPrunesDeletedFiles() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = HistoryStore(historyRoot: root)
        let reads = HistorySearchReadRecorder()
        let store = HistoryStore(historyRoot: root, searchDataLoader: { try reads.load($0) })
        var transcript = Transcript(sourceFileName: "notes.wav", fullText: "alpha")
        let unchanged = Transcript(sourceFileName: "unchanged.wav", fullText: "needle")
        let url = root.appendingPathComponent("\(transcript.id.uuidString).json")
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)
        func setModificationDate(_ offset: TimeInterval) throws {
            try FileManager.default.setAttributes(
                [.modificationDate: baseDate.addingTimeInterval(offset)], ofItemAtPath: url.path
            )
        }
        try writer.save(transcript)
        try writer.save(unchanged)
        try setModificationDate(0)
        XCTAssertEqual(store.search(query: "alpha").map(\.id), [transcript.id])
        XCTAssertEqual(reads.total, 2)

        // 同じサイズで更新日時だけが変わったファイルも再読み込みする。
        transcript.fullText = "bravo"
        try writer.save(transcript)
        try setModificationDate(10)
        XCTAssertTrue(store.search(query: "alpha").isEmpty)
        XCTAssertEqual(store.search(query: "bravo").first?.fullText, "bravo")
        XCTAssertEqual(reads.total, 3)

        // 更新日時を維持したままサイズが変わった場合も無効化する。
        transcript.fullText = "a much longer replacement"
        try writer.save(transcript)
        try setModificationDate(10)
        XCTAssertEqual(store.search(query: "replacement").map(\.id), [transcript.id])
        XCTAssertEqual(reads.total, 4)

        let added = Transcript(sourceFileName: "ADDED.wav", fullText: "new entry")
        try writer.save(added)
        XCTAssertEqual(store.search(query: "added").map(\.id), [added.id])
        XCTAssertEqual(reads.total, 5)

        try Data("invalid JSON".utf8).write(to: url, options: .atomic)
        try setModificationDate(20)
        XCTAssertTrue(store.search(query: "replacement").isEmpty)
        XCTAssertTrue(store.search(query: "replacement").isEmpty)
        XCTAssertEqual(reads.total, 6)
        try writer.save(transcript)
        try setModificationDate(30)
        XCTAssertEqual(store.search(query: "replacement").map(\.id), [transcript.id])
        XCTAssertEqual(reads.total, 7)

        try FileManager.default.removeItem(at: url)
        XCTAssertTrue(store.search(query: "replacement").isEmpty)
        XCTAssertEqual(reads.total, 7)
        // 同じパス・メタデータで復活しても、削除済みエントリを使い回さない。
        try writer.save(transcript)
        try setModificationDate(30)
        XCTAssertEqual(store.search(query: "replacement").map(\.id), [transcript.id])
        XCTAssertEqual(reads.total, 8)
        XCTAssertEqual(reads.count(for: root.appendingPathComponent("\(unchanged.id.uuidString).json")), 1)

        try FileManager.default.removeItem(at: root)
        XCTAssertTrue(store.search(query: "needle").isEmpty)
        try writer.save(unchanged)
        XCTAssertEqual(store.search(query: "needle").map(\.id), [unchanged.id])
        XCTAssertEqual(reads.total, 9)
    }

    func testHistoryStoreSearchInvalidatesOwnSavesAndDeletesWithUnchangedMetadata() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        // 同じディレクトリでも基準 URL や ./ の有無が違う表現を明示的に使う。
        let relativeRoot = try XCTUnwrap(URL(string: "./", relativeTo: root))
        XCTAssertEqual(relativeRoot.standardizedFileURL.path, root.standardizedFileURL.path)
        let reads = HistorySearchReadRecorder()
        let store = HistoryStore(historyRoot: relativeRoot, searchDataLoader: { try reads.load($0) })
        var transcript = Transcript(sourceFileName: "notes.wav", fullText: "alpha")
        let url = root.appendingPathComponent("\(transcript.id.uuidString).json")
        let date = Date(timeIntervalSince1970: 1_700_000_000)
        func restoreModificationDate() throws {
            try FileManager.default.setAttributes([.modificationDate: date], ofItemAtPath: url.path)
        }
        try store.save(transcript)
        try restoreModificationDate()
        XCTAssertEqual(store.search(query: "alpha").map(\.id), [transcript.id])
        XCTAssertEqual(reads.total, 1)

        transcript.fullText = "bravo"
        try store.save(transcript)
        try restoreModificationDate()
        XCTAssertTrue(store.search(query: "alpha").isEmpty)
        XCTAssertEqual(store.search(query: "bravo").map(\.id), [transcript.id])
        XCTAssertEqual(reads.total, 2)

        store.delete(transcript)
        // 次の検索より前に別ストアが同サイズで再作成しても、delete 前の本文は返さない。
        transcript.fullText = "alpha"
        try HistoryStore(historyRoot: root).save(transcript)
        try restoreModificationDate()
        XCTAssertTrue(store.search(query: "bravo").isEmpty)
        XCTAssertEqual(store.search(query: "alpha").map(\.id), [transcript.id])
        XCTAssertEqual(reads.total, 3)
    }

    func testHistoryStoreSearchRetriesReadFailuresAndSerializesConcurrentCacheAccess() throws {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let transcript = Transcript(sourceFileName: "meeting.wav", fullText: "needle")
        try HistoryStore(historyRoot: root).save(transcript)
        let reads = HistorySearchReadRecorder()
        let store = HistoryStore(
            historyRoot: root,
            searchDataLoader: { url in
                let data = try reads.load(url)
                if reads.count(for: url) == 1 { throw CocoaError(.fileReadNoPermission) }
                return data
            }
        )
        XCTAssertTrue(store.search(query: "needle", limit: 0).isEmpty)
        XCTAssertEqual(reads.total, 0)
        XCTAssertTrue(store.search(query: "needle").isEmpty)
        XCTAssertEqual(reads.total, 1)

        DispatchQueue.concurrentPerform(iterations: 20) { index in
            let query = index.isMultiple(of: 2) ? "NEEDLE" : "MEETING"
            XCTAssertEqual(store.search(query: query).map(\.id), [transcript.id])
        }
        XCTAssertEqual(reads.total, 2, "A read failure must be retried, then concurrent searches must share the cache")
    }

    func testHistoryStoreDelete() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let store = HistoryStore(historyRoot: root)

        let transcript = Transcript(sourceFileName: "a.wav", fullText: "hello")
        try store.save(transcript)
        store.delete(transcript)

        XCTAssertTrue(store.recent().isEmpty)
        XCTAssertTrue(try FileManager.default.contentsOfDirectory(atPath: root.path).isEmpty)

    }

    func testSaveWithTemporaryWritesHistoryAndRecovery() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let recoveryURL = AppDirectories.tempTranscriptsDirectory.appendingPathComponent("recovery.json")
        let recoveryData = try? Data(contentsOf: recoveryURL)
        defer {
            if let recoveryData {
                try? recoveryData.write(to: recoveryURL, options: .atomic)
            } else {
                try? FileManager.default.removeItem(at: recoveryURL)
            }
        }

        let transcript = Transcript(sourceFileName: "meeting.wav", fullText: "hello")
        try HistoryStore(historyRoot: root).saveWithTemporary(transcript)

        let saved = try XCTUnwrap(HistoryStore(historyRoot: root).recent(limit: 1).first)
        XCTAssertEqual(saved.id, transcript.id)
        XCTAssertEqual(saved.fullText, transcript.fullText)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let recovered = try decoder.decode(Transcript.self, from: Data(contentsOf: recoveryURL))
        XCTAssertEqual(recovered.id, transcript.id)
        XCTAssertEqual(recovered.fullText, transcript.fullText)
    }

    // MARK: - Bounded LRU search cache & lazy full decode (#820)

    func testHistoryStoreSearchCacheEnforcesEntryAndByteLimits() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = HistoryStore(historyRoot: root)
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        for index in 0..<5 {
            let transcript = Transcript(
                sourceFileName: "item-\(index).wav",
                createdAt: baseDate.addingTimeInterval(Double(index)),
                fullText: "keyword-\(index) " + String(repeating: "a", count: 200)
            )
            try writer.save(transcript)
        }

        // 件数上限 2 のキャッシュでは、5 件走査してもキャッシュ保持件数が 2 以下に収まる。
        let entryBoundedStore = HistoryStore(
            historyRoot: root,
            maxSearchCacheEntries: 2,
            maxSearchCacheBytes: 1024 * 1024
        )
        let matches = entryBoundedStore.search(query: "keyword", limit: 10)
        XCTAssertEqual(matches.count, 5, "キャッシュ上限より多い履歴でも検索結果は全件返すこと")
        XCTAssertLessThanOrEqual(entryBoundedStore.searchCacheEntryCountForTesting, 2)

        // バイト上限を超えるエントリはキャッシュに常駐させない（結果自体は返す）。
        let byteBoundedStore = HistoryStore(
            historyRoot: root,
            maxSearchCacheEntries: 50,
            maxSearchCacheBytes: 100
        )
        XCTAssertEqual(byteBoundedStore.search(query: "keyword-0", limit: 10).count, 1)
        XCTAssertLessThanOrEqual(byteBoundedStore.searchCacheBytesForTesting, 100)
        XCTAssertEqual(byteBoundedStore.searchCacheEntryCountForTesting, 0)
    }

    func testHistoryStoreSearchLoadsFullTranscriptOnlyForReturnedMatches() throws {
        let root = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        defer { try? FileManager.default.removeItem(at: root) }
        let writer = HistoryStore(historyRoot: root)
        let baseDate = Date(timeIntervalSince1970: 1_700_000_000)

        let transcripts = (0..<10).map { index in
            Transcript(
                sourceFileName: "doc-\(index).wav",
                createdAt: baseDate.addingTimeInterval(Double(index)),
                fullText: index < 6 ? "shared-needle \(index)" : "unrelated \(index)",
                segments: [TranscriptSegment(startTime: 0, endTime: 1, text: "seg-\(index)")]
            )
        }
        for item in transcripts {
            try writer.save(item)
        }

        let fullReads = HistoryTranscriptReadProbe()
        let store = HistoryStore(
            historyRoot: root,
            readTranscriptData: { try fullReads.read($0) }
        )

        let results = store.search(query: "shared-needle", limit: 2)
        XCTAssertEqual(results.map(\.id), [transcripts[5].id, transcripts[4].id])
        XCTAssertEqual(results.first?.segments.first?.text, "seg-5")
        XCTAssertEqual(fullReads.urls.count, 2, "不一致や limit 外の履歴は完全デコードしないこと")
    }

    func testApplyFullTextEditSingleLineDistributesAcrossSegmentsWithoutCharacterArray() {
        var ascii = Transcript(
            sourceFileName: "en.wav",
            fullText: "one two three",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 1, text: "alpha"),
                TranscriptSegment(startTime: 1, endTime: 2, text: "bravo"),
                TranscriptSegment(startTime: 2, endTime: 3, text: "charlie")
            ]
        )
        ascii.applyFullTextEdit("Hello   Swift   today")
        XCTAssertEqual(ascii.fullText, "Hello   Swift   today")
        XCTAssertEqual(ascii.segments.map(\.text), ["Hello", "Swift", "today"])

        var cjkAndEmoji = Transcript(
            sourceFileName: "ja.wav",
            fullText: "",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 2, text: ""),
                TranscriptSegment(startTime: 2, endTime: 4, text: "")
            ]
        )
        cjkAndEmoji.applyFullTextEdit("👨‍👩‍👧‍👦こんにちは世界🇯🇵")
        XCTAssertEqual(cjkAndEmoji.segments.map(\.text).joined(), "👨‍👩‍👧‍👦こんにちは世界🇯🇵")
        XCTAssertFalse(cjkAndEmoji.segments[0].text.isEmpty)
        XCTAssertFalse(cjkAndEmoji.segments[1].text.isEmpty)

        var whitespaceOnly = Transcript(
            sourceFileName: "ws.wav",
            fullText: "a",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 1, text: "a"),
                TranscriptSegment(startTime: 1, endTime: 2, text: "b")
            ]
        )
        whitespaceOnly.applyFullTextEdit("     ")
        XCTAssertEqual(whitespaceOnly.segments.map(\.text), ["", ""])
    }
}

/// ストアと検索 ViewModel の回帰テストで、実ファイルの読み込み回数を検証する。
final class HistorySearchReadRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]

    var total: Int {
        lock.lock()
        defer { lock.unlock() }
        return counts.values.reduce(0, +)
    }

    func count(for url: URL) -> Int {
        lock.lock()
        defer { lock.unlock() }
        return counts[url.standardizedFileURL.path, default: 0]
    }

    func load(_ url: URL) throws -> Data {
        lock.lock()
        counts[url.standardizedFileURL.path, default: 0] += 1
        lock.unlock()
        return try Data(contentsOf: url)
    }
}

// temporaryDirectory と enumerator の URL は、ベース URL や /var の別名が異なり得る。
private func historyFilePath(_ url: URL) -> String {
    url.resolvingSymlinksInPath().standardizedFileURL.path
}

private final class HistoryTranscriptReadProbe: @unchecked Sendable {
    private let lock = NSLock()
    private var recordedURLs: [URL] = []

    var urls: [URL] {
        lock.lock()
        defer { lock.unlock() }
        return recordedURLs
    }

    func read(_ url: URL) throws -> Data {
        lock.lock()
        recordedURLs.append(url)
        lock.unlock()
        return try Data(contentsOf: url)
    }

    func reset() {
        lock.lock()
        defer { lock.unlock() }
        recordedURLs.removeAll()
    }
}
