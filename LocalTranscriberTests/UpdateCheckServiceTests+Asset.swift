import XCTest

@testable import LocalTranscriber

extension UpdateCheckServiceTests {
    // Given: asset が無いリリース
    // When: checkForUpdate を実行
    // Then: fallback URL を使う
    func testCheckForUpdateUsesFallbackWhenAssetMissing() async {
        MockURLProtocol.requestHandler = { _ in
            let json = """
                {
                  "tag_name": "v0.2.0",
                  "body": null,
                  "html_url": "https://github.com/T3pp31/Transnote/releases/tag/v0.2.0",
                  "repository": {
                    "full_name": "T3pp31/Transnote"
                  },
                  "assets": []
                }
                """
            let response = HTTPURLResponse(
                url: self.config.githubReleasesAPIURL,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, Data(json.utf8))
        }

        let service = UpdateCheckService(
            config: config,
            session: session,
            currentVersionProvider: { "0.1.0" },
            defaults: defaults
        )

        let offer = await service.checkForUpdate()
        XCTAssertEqual(offer?.downloadURL, config.updateDownloadFallbackURL)
    }

    // Given: 不正なダウンロード URL が返る
    // When: checkForUpdate を実行
    // Then: fallback URL を使う
    func testCheckForUpdateUsesFallbackWhenAssetURLIsNotAllowed() async {
        MockURLProtocol.requestHandler = { _ in
            let json = """
                {
                  "tag_name": "v0.2.0",
                  "body": null,
                  "html_url": "https://github.com/T3pp31/Transnote/releases/tag/v0.2.0",
                  "repository": {
                    "full_name": "T3pp31/Transnote"
                  },
                  "assets": [
                    {
                      "name": "Transnote.dmg",
                      "browser_download_url": "https://evil.example.com/malware.dmg"
                    }
                  ]
                }
                """
            let response = HTTPURLResponse(
                url: self.config.githubReleasesAPIURL,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, Data(json.utf8))
        }

        let service = UpdateCheckService(
            config: config,
            session: session,
            currentVersionProvider: { "0.1.0" },
            defaults: defaults
        )

        let offer = await service.checkForUpdate()
        XCTAssertEqual(offer?.downloadURL, config.updateDownloadFallbackURL)
    }

    // Given: 不正な asset URL と不正な fallback
    // When: checkForUpdate を実行
    // Then: nil を返す
    func testCheckForUpdateReturnsNilWhenNoAllowedDownloadURL() async {
        let unsafeConfig = AppConfig(
            supportedExtensions: ["wav"],
            defaultModelID: "base",
            defaultLanguageID: "auto",
            modelsDirectoryName: "Models",
            models: [],
            languages: [],
            updateCheckEnabled: true,
            expectedGitHubRepository: "T3pp31/Transnote",
            githubReleasesAPIURL: config.githubReleasesAPIURL,
            updateDownloadFallbackURL: URL(string: "https://evil.example.com/fallback.dmg")!,
            updateDMGAssetName: "Transnote.dmg",
            allowedUpdateDownloadHosts: ["github.com", "objects.githubusercontent.com"],
            maxImportFileSizeBytes: 524_288_000
        )

        MockURLProtocol.requestHandler = { _ in
            let json = """
                {
                  "tag_name": "v0.2.0",
                  "body": null,
                  "html_url": "https://github.com/T3pp31/Transnote/releases/tag/v0.2.0",
                  "repository": {
                    "full_name": "T3pp31/Transnote"
                  },
                  "assets": [
                    {
                      "name": "Transnote.dmg",
                      "browser_download_url": "file:///tmp/malware.dmg"
                    }
                  ]
                }
                """
            let response = HTTPURLResponse(
                url: unsafeConfig.githubReleasesAPIURL,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, Data(json.utf8))
        }

        let service = UpdateCheckService(
            config: unsafeConfig,
            session: session,
            currentVersionProvider: { "0.1.0" },
            defaults: defaults
        )

        let offer = await service.checkForUpdate()
        XCTAssertNil(offer)
    }

    // Given: 期待する DMG 以外の .dmg のみが添付されたリリース
    // When: checkForUpdate を実行
    // Then: fallback URL を使う
    func testCheckForUpdateUsesFallbackWhenOnlyUnexpectedDMGExists() async {
        MockURLProtocol.requestHandler = { _ in
            let json = """
                {
                  "tag_name": "v0.2.0",
                  "body": null,
                  "html_url": "https://github.com/T3pp31/Transnote/releases/tag/v0.2.0",
                  "repository": {
                    "full_name": "T3pp31/Transnote"
                  },
                  "assets": [
                    {
                      "name": "Other.dmg",
                      "browser_download_url": "https://objects.githubusercontent.com/github-production-release-asset-2e65be/Other.dmg"
                    }
                  ]
                }
                """
            let response = HTTPURLResponse(
                url: self.config.githubReleasesAPIURL,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, Data(json.utf8))
        }

        let service = UpdateCheckService(
            config: config,
            session: session,
            currentVersionProvider: { "0.1.0" },
            defaults: defaults
        )

        let offer = await service.checkForUpdate()
        XCTAssertEqual(offer?.downloadURL, config.updateDownloadFallbackURL)
    }
}
