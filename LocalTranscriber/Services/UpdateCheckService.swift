import Foundation

struct UpdateOffer: Sendable, Equatable {
    let latestVersion: String
    let currentVersion: String
    let downloadURL: URL
    let sha256URL: URL?
    let releaseNotes: String?
}

protocol UpdateChecking: Sendable {
    func checkForUpdate() async -> UpdateOffer?
}

struct UpdateCheckService: UpdateChecking {
    private let config: AppConfig
    private let session: URLSession
    private let currentVersionProvider: @Sendable () -> String
    private let checkInterval: TimeInterval
    private let defaults: UserDefaults

    private static let maxResponseSize = 8 * 1024 * 1024
    private static let cachedReleaseResponseKey = "updateCachedReleaseResponse"

    init(
        config: AppConfig = .shared,
        session: URLSession = .shared,
        currentVersionProvider: @escaping @Sendable () -> String = { AppVersion.current() },
        checkInterval: TimeInterval = 6 * 60 * 60,
        defaults: UserDefaults = .standard
    ) {
        self.config = config
        self.session = session
        self.currentVersionProvider = currentVersionProvider
        self.checkInterval = checkInterval
        self.defaults = defaults
    }

    /// 確認間隔（秒）。6時間以内は API を呼ばない。
    private static let minimumCheckInterval: TimeInterval = 6 * 60 * 60

    func checkForUpdate() async -> UpdateOffer? {
        guard config.updateCheckEnabled else {
            return nil
        }

        // 前回確認から間隔内ならスキップ（起動ごとの API 呼び出しを防ぐ）
        if let lastCheck = defaults.object(forKey: "lastUpdateCheckDate") as? Date,
           Date().timeIntervalSince(lastCheck) < checkInterval {
            return nil
        }

        do {
            let release = try await loadLatestRelease()
            defaults.set(Date(), forKey: "lastUpdateCheckDate")
            let currentVersion = AppVersion.normalize(currentVersionProvider())
            let latestVersion = AppVersion.normalize(release.tagName)

            guard AppVersion.isNewer(latestVersion, than: currentVersion) else {
                AppLogger.info(
                    "App is up to date (current: \(currentVersion), latest: \(latestVersion))",
                    logger: AppLogger.general
                )
                return nil
            }

            guard let downloadURL = resolveDownloadURL(from: release.assets) else {
                AppLogger.error("Update check failed: no allowed download URL", logger: AppLogger.general)
                return nil
            }

            return UpdateOffer(
                latestVersion: latestVersion,
                currentVersion: currentVersion,
                downloadURL: downloadURL,
                sha256URL: resolveSHA256URL(from: release.assets),
                releaseNotes: release.body
            )
        } catch let error as UpdateCheckError {
            if case .notModified = error {
                // 304 Not Modified: 変更なし。エラーログは不要。
                defaults.set(Date(), forKey: "lastUpdateCheckDate")
                return nil
            }
            AppLogger.error("Update check failed: \(error)", logger: AppLogger.general)
            return nil
        } catch {
            AppLogger.error("Update check failed: \(error)", logger: AppLogger.general)
            return nil
        }
    }

    /// 条件付き GET の 304 は「サーバー上のリリースが前回取得時と同じ」という意味であり、
    /// 「更新が存在しない」という意味ではない。ETag と対になる本文キャッシュを使って再評価する。
    private func loadLatestRelease() async throws -> GitHubRelease {
        do {
            return try await fetchAndCacheLatestRelease()
        } catch let error as UpdateCheckError {
            guard case .notModified = error else {
                throw error
            }
            if let cachedRelease = cachedValidatedRelease() {
                return cachedRelease
            }

            // 本文キャッシュ導入前の旧版から ETag だけが残っている場合は、
            // 304 本文を復元できないため無条件 GET でキャッシュを再構築する。
            defaults.removeObject(forKey: "updateETag")
            return try await fetchAndCacheLatestRelease()
        }
    }

    private func fetchAndCacheLatestRelease() async throws -> GitHubRelease {
        let (release, etag, data) = try await fetchLatestRelease()
        defaults.set(data, forKey: Self.cachedReleaseResponseKey)
        if let etag {
            defaults.set(etag, forKey: "updateETag")
        } else {
            defaults.removeObject(forKey: "updateETag")
        }
        return release
    }

    private func cachedValidatedRelease() -> GitHubRelease? {
        guard let data = defaults.data(forKey: Self.cachedReleaseResponseKey),
              data.count <= Self.maxResponseSize,
              let release = try? JSONDecoder().decode(GitHubRelease.self, from: data),
              isValidRepository(release) else {
            return nil
        }
        return release
    }

    private func fetchLatestRelease() async throws -> (GitHubRelease, String?, Data) {
        var request = URLRequest(url: config.githubReleasesAPIURL)
        request.httpMethod = "GET"
        request.timeoutInterval = 10
        request.setValue("application/vnd.github+json", forHTTPHeaderField: "Accept")
        request.setValue("Transnote", forHTTPHeaderField: "User-Agent")

        // 前回取得時の ETag があれば If-None-Match で送信し、304 ではキャッシュ本文を再利用する
        if let etag = defaults.string(forKey: "updateETag") {
            request.setValue(etag, forHTTPHeaderField: "If-None-Match")
        }

        // 同じ GET のヘッダと本文をストリーミングで受け取り、全量バッファリングを避ける。
        let (bytes, response) = try await session.bytes(for: request)
        defer { bytes.task.cancel() }
        guard response.expectedContentLength <= Int64(Self.maxResponseSize) else {
            throw UpdateCheckError.responseTooLarge
        }
        guard let httpResponse = response as? HTTPURLResponse else {
            throw UpdateCheckError.invalidResponse
        }
        guard (200...299).contains(httpResponse.statusCode) else {
            if httpResponse.statusCode == 304 {
                throw UpdateCheckError.notModified
            }
            throw UpdateCheckError.httpStatus(httpResponse.statusCode)
        }

        var data = Data()
        for try await byte in bytes {
            // Content-Length の欠落・過少申告時も、保持する本文は 8 MB までに制限する。
            guard data.count < Self.maxResponseSize else {
                throw UpdateCheckError.responseTooLarge
            }
            data.append(byte)
        }

        let release = try JSONDecoder().decode(GitHubRelease.self, from: data)
        guard isValidRepository(release) else {
            throw UpdateCheckError.invalidResponse
        }
        return (release, httpResponse.value(forHTTPHeaderField: "ETag"), data)
    }

    /// `repository.full_name` がある場合は期待値と一致すること。欠落・一致いずれでも `html_url` は必ず検証する。
    private func isValidRepository(_ release: GitHubRelease) -> Bool {
        if let fullName = release.repository?.fullName,
           fullName != config.expectedGitHubRepository {
            return false
        }
        return UpdateRepositoryValidator.matchesReleaseHTMLURL(
            release.htmlURL,
            expectedRepository: config.expectedGitHubRepository
        )
    }

    private func resolveSHA256URL(from assets: [GitHubReleaseAsset]) -> URL? {
        guard let asset = assets.first(where: { $0.name.hasSuffix(".sha256") }) else {
            return nil
        }
        return UpdateURLValidator.isAllowedDownloadURL(
            asset.browserDownloadURL,
            allowedHosts: config.allowedUpdateDownloadHosts
        ) ? asset.browserDownloadURL : nil
    }

    private func resolveDownloadURL(from assets: [GitHubReleaseAsset]) -> URL? {
        guard let preferred = assets.first(where: { $0.name == config.updateDMGAssetName }) else {
            return validatedFallbackURL()
        }

        return UpdateURLValidator.validatedDownloadURL(
            preferred.browserDownloadURL,
            fallback: config.updateDownloadFallbackURL,
            allowedHosts: config.allowedUpdateDownloadHosts
        )
    }

    private func validatedFallbackURL() -> URL? {
        UpdateURLValidator.isAllowedDownloadURL(
            config.updateDownloadFallbackURL,
            allowedHosts: config.allowedUpdateDownloadHosts
        ) ? config.updateDownloadFallbackURL : nil
    }
}

enum UpdateCheckError: Error, Equatable {
    case invalidResponse
    case httpStatus(Int)
    case notModified
    case responseTooLarge
}

private struct GitHubRelease: Decodable {
    let tagName: String
    let body: String?
    let assets: [GitHubReleaseAsset]
    let htmlURL: URL
    let repository: GitHubReleaseRepository?

    enum CodingKeys: String, CodingKey {
        case tagName = "tag_name"
        case body
        case assets
        case htmlURL = "html_url"
        case repository
    }
}

private struct GitHubReleaseRepository: Decodable {
    let fullName: String

    enum CodingKeys: String, CodingKey {
        case fullName = "full_name"
    }
}

private struct GitHubReleaseAsset: Decodable {
    let name: String
    let browserDownloadURL: URL

    enum CodingKeys: String, CodingKey {
        case name
        case browserDownloadURL = "browser_download_url"
    }
}
