import XCTest

@testable import LocalTranscriber

final class UpdateCheckServiceTests: XCTestCase {
    var session: URLSession!
    var config: AppConfig!
    var defaults: UserDefaults!
    var defaultsSuiteName: String!

    override func setUp() {
        super.setUp()
        defaultsSuiteName = "UpdateCheckServiceTests.\(UUID().uuidString)"
        defaults = UserDefaults(suiteName: defaultsSuiteName)
        MockURLProtocol.reset()
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [MockURLProtocol.self]
        session = URLSession(configuration: configuration)

        config = AppConfig(
            supportedExtensions: ["wav"],
            defaultModelID: "base",
            defaultLanguageID: "auto",
            modelsDirectoryName: "Models",
            models: [],
            languages: [],
            updateCheckEnabled: true,
            expectedGitHubRepository: "T3pp31/Transnote",
            githubReleasesAPIURL: URL(string: "https://api.github.com/repos/T3pp31/Transnote/releases/latest")!,
            updateDownloadFallbackURL: URL(
                string: "https://github.com/T3pp31/Transnote/releases/latest/download/Transnote.dmg"
            )!,
            updateDMGAssetName: "Transnote.dmg",
            allowedUpdateDownloadHosts: ["github.com", "objects.githubusercontent.com"],
            maxImportFileSizeBytes: 524_288_000
        )
    }

    override func tearDown() {
        session?.invalidateAndCancel()
        MockURLProtocol.reset()
        if let defaultsSuiteName {
            defaults?.removePersistentDomain(forName: defaultsSuiteName)
        }
        session = nil
        config = nil
        defaults = nil
        defaultsSuiteName = nil
        super.tearDown()
    }

    func releaseData(paddedTo size: Int) -> Data {
        let json = """
            {
              "tag_name": "v0.2.0",
              "html_url": "https://github.com/T3pp31/Transnote/releases/tag/v0.2.0",
              "assets": []
            }
            """
        var data = Data(json.utf8)
        data.append(Data(repeating: 0x20, count: size - data.count))
        return data
    }

    func assertRejectsUnfinishedResponse(
        headerFields: [String: String],
        data: Data? = nil,
        file: StaticString = #filePath,
        line: UInt = #line
    ) async {
        defaults.set("\"previous-etag\"", forKey: "updateETag")
        let cancelled = expectation(description: "本文の受信完了を待たずにリクエストをキャンセルする")
        let cancellationLock = NSLock()
        var didFulfillCancellation = false
        MockURLProtocol.stopLoadingHandler = {
            cancellationLock.lock()
            let shouldFulfill = !didFulfillCancellation
            didFulfillCancellation = true
            cancellationLock.unlock()
            if shouldFulfill {
                cancelled.fulfill()
            }
        }
        MockURLProtocol.loadingHandler = { urlProtocol in
            let response = HTTPURLResponse(
                url: self.config.githubReleasesAPIURL,
                statusCode: 200,
                httpVersion: nil,
                headerFields: headerFields
            )!
            urlProtocol.client?.urlProtocol(urlProtocol, didReceive: response, cacheStoragePolicy: .notAllowed)
            if let data {
                let split = data.count / 2
                urlProtocol.client?.urlProtocol(urlProtocol, didLoad: data.prefix(split))
                urlProtocol.client?.urlProtocol(urlProtocol, didLoad: data.dropFirst(split))
            }
            // EOF を送らない。全量を待つ実装ではタイムアウトし、早期中断を検出できる。
        }
        let service = UpdateCheckService(
            config: config,
            session: session,
            currentVersionProvider: { "0.1.0" },
            defaults: defaults
        )
        let check = Task { await service.checkForUpdate() }

        await fulfillment(of: [cancelled], timeout: 30)
        // 回帰時にタイムアウトしても、未完了の通信を残さない。
        check.cancel()
        let offer = await check.value

        XCTAssertNil(offer, file: file, line: line)
        XCTAssertEqual(MockURLProtocol.requestCount, 1, file: file, line: line)
        XCTAssertNil(defaults.object(forKey: "lastUpdateCheckDate"), file: file, line: line)
        XCTAssertEqual(defaults.string(forKey: "updateETag"), "\"previous-etag\"", file: file, line: line)
    }
}

final class MockURLProtocol: URLProtocol {
    static var requestHandler: ((URLRequest) throws -> (HTTPURLResponse, Data))?
    static var loadingHandler: ((MockURLProtocol) -> Void)?
    static var stopLoadingHandler: (() -> Void)?
    static var didReceiveRequest = false
    static var requestCount = 0

    static func reset() {
        requestHandler = nil
        loadingHandler = nil
        stopLoadingHandler = nil
        didReceiveRequest = false
        requestCount = 0
    }

    override class func canInit(with request: URLRequest) -> Bool {
        true
    }

    override class func canonicalRequest(for request: URLRequest) -> URLRequest {
        request
    }

    override func startLoading() {
        Self.requestCount += 1
        if let loadingHandler = Self.loadingHandler {
            loadingHandler(self)
            return
        }
        guard let handler = Self.requestHandler else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }

        do {
            let (response, data) = try handler(request)
            client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
            client?.urlProtocol(self, didLoad: data)
            client?.urlProtocolDidFinishLoading(self)
        } catch {
            client?.urlProtocol(self, didFailWithError: error)
        }
    }

    override func stopLoading() {
        Self.stopLoadingHandler?()
    }
}
