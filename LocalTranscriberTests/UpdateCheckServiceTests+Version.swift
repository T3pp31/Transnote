import XCTest

@testable import LocalTranscriber

extension UpdateCheckServiceTests {
    // Given: 現在版より新しいリリースと DMG asset
    // When: checkForUpdate を実行
    // Then: UpdateOffer を返す
    func testCheckForUpdateReturnsOfferWhenNewerVersionExists() async {
        defaults.set("\"previous-etag\"", forKey: "updateETag")
        MockURLProtocol.requestHandler = { request in
            XCTAssertEqual(request.httpMethod, "GET")
            XCTAssertEqual(request.value(forHTTPHeaderField: "Accept"), "application/vnd.github+json")
            XCTAssertEqual(request.value(forHTTPHeaderField: "User-Agent"), "Transnote")
            XCTAssertEqual(request.value(forHTTPHeaderField: "If-None-Match"), "\"previous-etag\"")
            let json = """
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

        XCTAssertEqual(offer?.latestVersion, "0.2.0")
        XCTAssertEqual(offer?.currentVersion, "0.1.0")
        XCTAssertEqual(
            offer?.downloadURL,
            URL(string: "https://objects.githubusercontent.com/github-production-release-asset-2e65be/Transnote.dmg")
        )
        XCTAssertEqual(offer?.releaseNotes, "Bug fixes")
        XCTAssertEqual(MockURLProtocol.requestCount, 1)
        XCTAssertNotNil(defaults.object(forKey: "lastUpdateCheckDate") as? Date)

        let repeatedOffer = await service.checkForUpdate()
        XCTAssertNil(repeatedOffer)
        XCTAssertEqual(MockURLProtocol.requestCount, 1)
    }

    // Given: 現在版と同じリリース
    // When: checkForUpdate を実行
    // Then: nil を返す
    func testCheckForUpdateReturnsNilWhenUpToDate() async {
        MockURLProtocol.requestHandler = { _ in
            let json = """
                {
                  "tag_name": "v0.1.0",
                  "body": null,
                  "html_url": "https://github.com/T3pp31/Transnote/releases/tag/v0.1.0",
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
        XCTAssertNil(offer)
    }
}
