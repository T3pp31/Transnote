import XCTest

@testable import LocalTranscriber

extension UpdateCheckServiceTests {
    // Given: 200 なら受理される有効な JSON 本文を HTTP 500 で返す
    // When: checkForUpdate を実行
    // Then: JSON decode 失敗ではなく HTTP status 検査で nil を返す
    func testCheckForUpdateReturnsNilOnHTTPError() async {
        let validReleaseJSON = """
            {
              "tag_name": "v0.2.0",
              "body": "Valid payload",
              "html_url": "https://github.com/T3pp31/Transnote/releases/tag/v0.2.0",
              "repository": {
                "full_name": "T3pp31/Transnote"
              },
              "assets": [
                {
                  "name": "Transnote.dmg",
                  "browser_download_url": "https://objects.githubusercontent.com/github-production-release-asset-2e65be/Transnote.dmg"
                }
              ]
            }
            """
        MockURLProtocol.requestHandler = { _ in
            let response = HTTPURLResponse(
                url: self.config.githubReleasesAPIURL,
                statusCode: 500,
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, Data(validReleaseJSON.utf8))
        }

        let service = UpdateCheckService(
            config: config,
            session: session,
            currentVersionProvider: { "0.1.0" },
            checkInterval: 0,
            defaults: defaults
        )

        let errorOffer = await service.checkForUpdate()
        XCTAssertNil(errorOffer)
        XCTAssertEqual(MockURLProtocol.requestCount, 1)
        XCTAssertNil(defaults.object(forKey: "lastUpdateCheckDate"))

        // 同一の JSON 本文が HTTP 200 であれば受理されることを対照確認する
        MockURLProtocol.requestHandler = { _ in
            let response = HTTPURLResponse(
                url: self.config.githubReleasesAPIURL,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, Data(validReleaseJSON.utf8))
        }
        let okOffer = await service.checkForUpdate()
        XCTAssertEqual(okOffer?.latestVersion, "0.2.0")
    }

    func testCheckForUpdateUpdatesThrottleOnNotModified() async {
        defaults.set("\"etag-304\"", forKey: "updateETag")
        let upToDateReleaseJSON = """
            {
              "tag_name": "v0.1.0",
              "html_url": "https://github.com/T3pp31/Transnote/releases/tag/v0.1.0",
              "assets": []
            }
            """
        defaults.set(Data(upToDateReleaseJSON.utf8), forKey: "updateCachedReleaseResponse")
        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.value(forHTTPHeaderField: "If-None-Match"), "\"etag-304\"")
            let response = HTTPURLResponse(
                url: self.config.githubReleasesAPIURL,
                statusCode: 304,
                httpVersion: nil,
                headerFields: ["ETag": "\"etag-304\""]
            )!
            return (response, Data())
        }

        let service = UpdateCheckService(
            config: config,
            session: session,
            currentVersionProvider: { "0.1.0" },
            checkInterval: 6 * 60 * 60,
            defaults: defaults
        )

        let offer = await service.checkForUpdate()
        XCTAssertNil(offer)
        XCTAssertEqual(MockURLProtocol.requestCount, 1)
        XCTAssertNotNil(defaults.object(forKey: "lastUpdateCheckDate") as? Date)
        XCTAssertEqual(defaults.string(forKey: "updateETag"), "\"etag-304\"")

        let repeatedOffer = await service.checkForUpdate()
        XCTAssertNil(repeatedOffer)
        XCTAssertEqual(MockURLProtocol.requestCount, 1)
    }

    // Given: checkInterval を省略したサービス
    // When: 前回確認から 6 時間の直前・直後に checkForUpdate を実行
    // Then: 既定の確認間隔は 6 時間で、間隔内は通信せず、経過後は API を呼ぶ
    func testCheckForUpdateDefaultIntervalIsSixHours() async {
        let sixHours: TimeInterval = 6 * 60 * 60
        let releaseJSON = """
            {
              "tag_name": "v0.2.0",
              "html_url": "https://github.com/T3pp31/Transnote/releases/tag/v0.2.0",
              "assets": []
            }
            """
        MockURLProtocol.requestHandler = { _ in
            let response = HTTPURLResponse(
                url: self.config.githubReleasesAPIURL,
                statusCode: 200,
                httpVersion: nil,
                headerFields: nil
            )!
            return (response, Data(releaseJSON.utf8))
        }
        let service = UpdateCheckService(
            config: config,
            session: session,
            currentVersionProvider: { "0.1.0" },
            defaults: defaults
        )

        defaults.set(Date().addingTimeInterval(-(sixHours - 60)), forKey: "lastUpdateCheckDate")
        let throttledOffer = await service.checkForUpdate()
        XCTAssertNil(throttledOffer)
        XCTAssertEqual(MockURLProtocol.requestCount, 0)

        defaults.set(Date().addingTimeInterval(-(sixHours + 60)), forKey: "lastUpdateCheckDate")
        let offer = await service.checkForUpdate()
        XCTAssertEqual(offer?.latestVersion, "0.2.0")
        XCTAssertEqual(MockURLProtocol.requestCount, 1)
    }

    func testCheckForUpdateRetriesWithoutLegacyETagWhenResponseCacheIsMissing() async {
        defaults.set("\"legacy-etag\"", forKey: "updateETag")
        let releaseJSON = """
            {
              "tag_name": "v0.2.0",
              "body": "Bug fixes",
              "html_url": "https://github.com/T3pp31/Transnote/releases/tag/v0.2.0",
              "repository": {
                "full_name": "T3pp31/Transnote"
              },
              "assets": [
                {
                  "name": "Transnote.dmg",
                  "browser_download_url": "https://objects.githubusercontent.com/github-production-release-asset-2e65be/Transnote.dmg"
                }
              ]
            }
            """
        var requestNumber = 0
        MockURLProtocol.requestHandler = { request in
            requestNumber += 1
            let statusCode: Int
            if requestNumber == 1 {
                statusCode = 304
                XCTAssertEqual(request.value(forHTTPHeaderField: "If-None-Match"), "\"legacy-etag\"")
            } else {
                statusCode = 200
                XCTAssertNil(request.value(forHTTPHeaderField: "If-None-Match"))
            }
            let response = HTTPURLResponse(
                url: self.config.githubReleasesAPIURL,
                statusCode: statusCode,
                httpVersion: nil,
                headerFields: ["ETag": "\"legacy-etag\""]
            )!
            return (response, statusCode == 200 ? Data(releaseJSON.utf8) : Data())
        }
        let service = UpdateCheckService(
            config: config,
            session: session,
            currentVersionProvider: { "0.1.0" },
            checkInterval: 0,
            defaults: defaults
        )

        let offer = await service.checkForUpdate()

        XCTAssertEqual(offer?.latestVersion, "0.2.0")
        XCTAssertEqual(MockURLProtocol.requestCount, 2)
        XCTAssertEqual(defaults.string(forKey: "updateETag"), "\"legacy-etag\"")
        XCTAssertNotNil(defaults.data(forKey: "updateCachedReleaseResponse"))
    }

    func testCheckForUpdateNotModifiedReusesCachedReleaseAndKeepsUpdateOffer() async {
        let releaseJSON = """
            {
              "tag_name": "v0.2.0",
              "body": "Bug fixes",
              "html_url": "https://github.com/T3pp31/Transnote/releases/tag/v0.2.0",
              "repository": {
                "full_name": "T3pp31/Transnote"
              },
              "assets": [
                {
                  "name": "Transnote.dmg",
                  "browser_download_url": "https://objects.githubusercontent.com/github-production-release-asset-2e65be/Transnote.dmg"
                }
              ]
            }
            """
        var requestNumber = 0
        MockURLProtocol.requestHandler = { request in
            requestNumber += 1
            let statusCode: Int
            if requestNumber == 1 {
                statusCode = 200
                XCTAssertNil(request.value(forHTTPHeaderField: "If-None-Match"))
            } else {
                statusCode = 304
                XCTAssertEqual(request.value(forHTTPHeaderField: "If-None-Match"), "\"release-etag\"")
            }
            let response = HTTPURLResponse(
                url: self.config.githubReleasesAPIURL,
                statusCode: statusCode,
                httpVersion: nil,
                headerFields: ["ETag": "\"release-etag\""]
            )!
            return (response, statusCode == 200 ? Data(releaseJSON.utf8) : Data())
        }
        let service = UpdateCheckService(
            config: config,
            session: session,
            currentVersionProvider: { "0.1.0" },
            checkInterval: 0,
            defaults: defaults
        )

        let firstOffer = await service.checkForUpdate()
        let secondOffer = await service.checkForUpdate()

        XCTAssertEqual(firstOffer?.latestVersion, "0.2.0")
        XCTAssertEqual(secondOffer?.latestVersion, "0.2.0")
        XCTAssertEqual(secondOffer?.downloadURL, firstOffer?.downloadURL)
        XCTAssertEqual(MockURLProtocol.requestCount, 2)
    }

    func testCheckForUpdateAcceptsResponsesUpToSizeLimit() async {
        let limit = 8 * 1024 * 1024
        for size in [limit - 1, limit] {
            let data = releaseData(paddedTo: size)
            MockURLProtocol.requestHandler = { _ in
                let response = HTTPURLResponse(
                    url: self.config.githubReleasesAPIURL,
                    statusCode: 200,
                    httpVersion: nil,
                    headerFields: ["Content-Length": String(size), "ETag": "\"boundary-etag\""]
                )!
                return (response, data)
            }
            let service = UpdateCheckService(
                config: config,
                session: session,
                currentVersionProvider: { "0.1.0" },
                checkInterval: 0,
                defaults: defaults
            )

            let offer = await service.checkForUpdate()

            XCTAssertEqual(offer?.latestVersion, "0.2.0", "size: \(size)")
            XCTAssertEqual(defaults.string(forKey: "updateETag"), "\"boundary-etag\"")
        }
        XCTAssertEqual(MockURLProtocol.requestCount, 2)
    }

    func testCheckForUpdateRejectsOversizedContentLengthBeforeBodyCompletes() async {
        await assertRejectsUnfinishedResponse(
            headerFields: ["Content-Length": String(8 * 1024 * 1024 + 1)],
            data: Data(repeating: 0, count: 64 * 1024)
        )
    }

    func testCheckForUpdateCancelsOversizedBodyWithoutContentLength() async {
        await assertRejectsUnfinishedResponse(
            headerFields: [:],
            data: releaseData(paddedTo: 8 * 1024 * 1024 + 1)
        )
    }

    func testCheckForUpdateCancelsOversizedBodyWithUnderreportedContentLength() async {
        await assertRejectsUnfinishedResponse(
            headerFields: ["Content-Length": "1"],
            data: releaseData(paddedTo: 8 * 1024 * 1024 + 1)
        )
    }

    func testCheckForUpdateReturnsNilWhenBodyStreamFails() async {
        defaults.set("\"previous-etag\"", forKey: "updateETag")
        MockURLProtocol.loadingHandler = { urlProtocol in
            let response = HTTPURLResponse(
                url: self.config.githubReleasesAPIURL,
                statusCode: 200,
                httpVersion: nil,
                headerFields: ["ETag": "\"incomplete-etag\""]
            )!
            urlProtocol.client?.urlProtocol(urlProtocol, didReceive: response, cacheStoragePolicy: .notAllowed)
            urlProtocol.client?.urlProtocol(urlProtocol, didLoad: Data("{\"tag_name\":".utf8))
            urlProtocol.client?.urlProtocol(urlProtocol, didFailWithError: URLError(.networkConnectionLost))
        }
        let service = UpdateCheckService(
            config: config,
            session: session,
            currentVersionProvider: { "0.1.0" },
            defaults: defaults
        )

        let offer = await service.checkForUpdate()

        XCTAssertNil(offer)
        XCTAssertEqual(MockURLProtocol.requestCount, 1)
        XCTAssertNil(defaults.object(forKey: "lastUpdateCheckDate"))
        XCTAssertEqual(defaults.string(forKey: "updateETag"), "\"previous-etag\"")
    }

    // Given: 更新チェックが無効
    // When: checkForUpdate を実行
    // Then: ネットワークに触れず nil を返す
    func testCheckForUpdateSkipsWhenDisabled() async {
        let disabledConfig = AppConfig(
            supportedExtensions: ["wav"],
            defaultModelID: "base",
            defaultLanguageID: "auto",
            modelsDirectoryName: "Models",
            models: [],
            languages: [],
            updateCheckEnabled: false,
            expectedGitHubRepository: config.expectedGitHubRepository,
            githubReleasesAPIURL: config.githubReleasesAPIURL,
            updateDownloadFallbackURL: config.updateDownloadFallbackURL,
            updateDMGAssetName: "Transnote.dmg",
            allowedUpdateDownloadHosts: config.allowedUpdateDownloadHosts,
            maxImportFileSizeBytes: config.maxImportFileSizeBytes
        )

        MockURLProtocol.requestHandler = { _ in
            MockURLProtocol.didReceiveRequest = true
            throw URLError(.badURL)
        }

        let service = UpdateCheckService(
            config: disabledConfig,
            session: session,
            currentVersionProvider: { "0.1.0" },
            defaults: defaults
        )

        let offer = await service.checkForUpdate()
        XCTAssertNil(offer)
        XCTAssertFalse(MockURLProtocol.didReceiveRequest)
    }
}
