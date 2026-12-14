import Foundation

/// 文字起こし履歴を Application Support/History に JSON で保存・読み込みする。
struct HistoryStore: Sendable {
    static let defaultMaxSearchCacheEntries = 200
    static let defaultMaxSearchCacheBytes = 16 * 1024 * 1024

    private let historyRoot: URL
    private let temporaryRoot: URL
    private let fileManager: FileManager
    private let searchDataLoader: @Sendable (URL) throws -> Data
    private let searchCache: HistorySearchCache
    private let readTranscriptData: @Sendable (URL) throws -> Data

    // 別インスタンスの検索と保存でも、本文とメタデータの対応が崩れないようにする。
    private static let metadataLock = NSLock()

    private struct FileVersion: Codable, Equatable {
        let modificationTime: TimeInterval
        let size: UInt64
        let fileNumber: UInt64
    }

    private struct RecentMetadata: Codable {
        let createdAt: Date
        let fileVersion: FileVersion
    }

    /// 検索スキャン用の軽量デコード型。巨大な segments 配列をデコード・保持せずに一致判定する。
    private struct SearchDocument: Decodable {
        let sourceFileName: String
        let createdAt: Date
        let fullText: String
        let schemaVersion: Int

        private enum CodingKeys: String, CodingKey {
            case sourceFileName, createdAt, fullText, schemaVersion
        }

        init(from decoder: Decoder) throws {
            let container = try decoder.container(keyedBy: CodingKeys.self)
            sourceFileName = try container.decode(String.self, forKey: .sourceFileName)
            createdAt = try container.decode(Date.self, forKey: .createdAt)
            fullText = try container.decode(String.self, forKey: .fullText)
            let rawVersion =
                try container.decodeIfPresent(Int.self, forKey: .schemaVersion)
                ?? Transcript.currentSchemaVersion
            guard rawVersion >= 1, rawVersion <= Transcript.currentSchemaVersion else {
                throw DecodingError.dataCorrupted(
                    .init(
                        codingPath: container.codingPath, debugDescription: "Unsupported schemaVersion: \(rawVersion)")
                )
            }
            schemaVersion = rawVersion
        }
    }

    /// - Parameter searchDataLoader: 検索キャッシュの再利用と読み込み失敗を検証するための差し替え。
    init(
        historyRoot: URL = AppDirectories.historyDirectory,
        temporaryRoot: URL = AppDirectories.tempTranscriptsDirectory,
        fileManager: FileManager = .default,
        searchDataLoader: @escaping @Sendable (URL) throws -> Data = { try Data(contentsOf: $0) },
        readTranscriptData: @escaping @Sendable (URL) throws -> Data = { try Data(contentsOf: $0) },
        maxSearchCacheEntries: Int = HistoryStore.defaultMaxSearchCacheEntries,
        maxSearchCacheBytes: Int = HistoryStore.defaultMaxSearchCacheBytes
    ) {
        self.historyRoot = historyRoot
        self.temporaryRoot = temporaryRoot
        self.fileManager = fileManager
        self.searchDataLoader = searchDataLoader
        self.readTranscriptData = readTranscriptData
        self.searchCache = HistorySearchCache(
            maxEntries: maxSearchCacheEntries,
            maxBytes: maxSearchCacheBytes
        )
    }

    var searchCacheEntryCountForTesting: Int {
        searchCache.entryCount
    }

    var searchCacheBytesForTesting: Int {
        searchCache.currentBytes
    }

    func save(_ transcript: Transcript) throws {
        let data = try encode(transcript)
        try write(data, for: transcript)
    }

    /// 履歴と復旧用の両方へ同じエンコード結果を書き出す。
    /// 同一 Transcript を2回エンコードするコストを避けるため。
    func saveWithTemporary(_ transcript: Transcript) throws {
        let data = try encode(transcript)
        // 履歴と復旧用は別ディレクトリのため、片方の失敗でもう片方の試行を妨げない。
        var historyError: Error?
        do {
            try write(data, for: transcript)
        } catch {
            historyError = error
        }
        try writeTemporary(data)
        if let historyError { throw historyError }
    }

    /// 履歴本文・最近の履歴メタデータ・復旧データで同じ日時形式（ISO 8601）を使い、保存済み JSON との互換性を保つ。
    private static func makeEncoder() -> JSONEncoder {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        return encoder
    }

    private static func makeDecoder() -> JSONDecoder {
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        return decoder
    }

    /// 本文とメタデータの対応を保つ区間だけを直列化する。検索キャッシュのロックはこの内側で取らない。
    private static func withMetadataLock<T>(_ body: () throws -> T) rethrows -> T {
        metadataLock.lock()
        defer { metadataLock.unlock() }
        return try body()
    }

    private func historyURL(for transcript: Transcript) -> URL {
        historyRoot.appendingPathComponent("\(transcript.id.uuidString).json")
    }

    private var recoveryURL: URL {
        temporaryRoot.appendingPathComponent("recovery.json")
    }

    private func encode(_ transcript: Transcript) throws -> Data {
        try Self.makeEncoder().encode(transcript)
    }

    private func write(_ data: Data, for transcript: Transcript) throws {
        let url = historyURL(for: transcript)
        try Self.withMetadataLock {
            try fileManager.createDirectory(at: historyRoot, withIntermediateDirectories: true)
            try data.write(to: url, options: .atomic)
            if let version = fileVersion(at: url) {
                saveRecentMetadata(createdAt: transcript.createdAt, fileVersion: version, at: url)
            }
        }
        // 本文を置き換えた後に無効化する。これより前に読み込みを始めた検索の結果はキャッシュへ登録されない。
        searchCache.invalidate(url)
    }

    private func writeTemporary(_ data: Data) throws {
        try fileManager.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        try data.write(to: recoveryURL, options: .atomic)
    }

    func recent(
        limit: Int = 50,
        isCancelled: @Sendable () -> Bool = { Task.isCancelled }
    ) -> [Transcript] {
        guard limit > 0, !isCancelled() else { return [] }
        guard
            let enumerator = fileManager.enumerator(
                at: historyRoot,
                includingPropertiesForKeys: [.isRegularFileKey],
                options: [.skipsHiddenFiles]
            )
        else { return [] }

        var candidates: [(url: URL, createdAt: Date)] = []
        for case let url as URL in enumerator {
            guard !isCancelled() else { return [] }
            guard let createdAt = recentCreationDate(at: url) else { continue }
            candidates.append((url, createdAt))
        }
        candidates.sort { $0.createdAt > $1.createdAt }

        return loadTranscripts(from: candidates.map(\.url), limit: limit, isCancelled: isCancelled)
            .sorted { $0.createdAt > $1.createdAt }
    }

    /// 候補を先頭から読み込み、デコードできた上位 limit 件を候補の順で返す。キャンセル時は空配列。
    private func loadTranscripts(from urls: [URL], limit: Int, isCancelled: () -> Bool) -> [Transcript] {
        var items: [Transcript] = []
        items.reserveCapacity(min(limit, urls.count))
        for url in urls {
            guard !isCancelled() else { return [] }
            guard let transcript = loadTranscript(at: url) else { continue }
            items.append(transcript)
            if items.count == limit { break }
        }
        return items
    }

    private func loadTranscript(at url: URL) -> Transcript? {
        loadTranscript(at: url, using: readTranscriptData)
    }

    private func loadTranscript(at url: URL, using read: (URL) throws -> Data) -> Transcript? {
        guard let data = try? read(url) else { return nil }
        return try? Self.makeDecoder().decode(Transcript.self, from: data)
    }

    private func fileVersion(at url: URL) -> FileVersion? {
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path),
            attributes[.type] as? FileAttributeType == .typeRegular,
            let date = attributes[.modificationDate] as? Date,
            let size = attributes[.size] as? NSNumber,
            let number = attributes[.systemFileNumber] as? NSNumber
        else { return nil }
        return FileVersion(
            modificationTime: date.timeIntervalSince1970, size: size.uint64Value, fileNumber: number.uint64Value
        )
    }

    private func recentMetadataURL(for url: URL) -> URL {
        // 本文と同じ場所の隠しファイルにし、履歴の再帰列挙・全文検索から除外する。
        url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).recent-v1.json")
    }

    private func saveRecentMetadata(createdAt: Date, fileVersion: FileVersion, at url: URL) {
        // 本文と同じ日時精度にする。ファイル更新日時は小数秒を失わない数値で保存する。
        let metadata = RecentMetadata(createdAt: createdAt, fileVersion: fileVersion)
        guard let data = try? Self.makeEncoder().encode(metadata) else { return }
        // キャッシュの保存失敗は履歴本文の保存・読み込みを失敗させない。
        try? data.write(to: recentMetadataURL(for: url), options: .atomic)
    }

    private func recentCreationDate(at url: URL) -> Date? {
        Self.metadataLock.lock()
        defer { Self.metadataLock.unlock() }

        guard let version = fileVersion(at: url) else { return nil }
        if let data = try? Data(contentsOf: recentMetadataURL(for: url)),
            let metadata = try? Self.makeDecoder().decode(RecentMetadata.self, from: data),
            metadata.fileVersion == version
        {
            return metadata.createdAt
        }

        // 旧履歴・外部変更・キャッシュ破損時だけ本文を読み、次回以降のために再構築する。
        guard let transcript = loadTranscript(at: url) else { return nil }
        if fileVersion(at: url) == version {
            saveRecentMetadata(createdAt: transcript.createdAt, fileVersion: version, at: url)
        }
        return transcript.createdAt
    }

    /// 全文・ファイル名を対象に履歴を検索する。
    /// 検索スキャンでは segments を含まない軽量メタデータのみをデコードし、
    /// 上限付き LRU キャッシュで常駐メモリを抑えつつ、上位 limit 件のみ完全な Transcript を読み込む。
    func search(
        query: String,
        limit: Int = 50,
        isCancelled: @Sendable () -> Bool = { Task.isCancelled }
    ) -> [Transcript] {
        guard limit > 0, !isCancelled() else { return [] }
        let normalized = query.lowercased()
        guard !normalized.isEmpty else { return recent(limit: limit, isCancelled: isCancelled) }
        guard let matches = searchMatches(normalized, isCancelled: isCancelled) else { return [] }
        // 実際に返す上位 limit 件だけ完全な Transcript（segments 含む）を読み込む。
        return loadTranscripts(from: matches.map(\.url), limit: limit, isCancelled: isCancelled)
    }

    /// 一致した履歴を作成日時の新しい順で返す。キャンセル時は nil。
    /// 列挙・読み込み・デコードはロック外で行い、保存・削除・一覧や他の検索を走査全体の間待たせない。
    /// キャッシュの参照・登録・prune だけが HistorySearchCache の短いロック区間で行われる。
    private func searchMatches(
        _ normalized: String,
        isCancelled: () -> Bool
    ) -> [(url: URL, createdAt: Date)]? {
        let scan = searchCache.beginScan()
        let resourceKeys: Set<URLResourceKey> = [.isRegularFileKey, .contentModificationDateKey, .fileSizeKey]
        guard
            let enumerator = fileManager.enumerator(
                at: historyRoot,
                includingPropertiesForKeys: Array(resourceKeys),
                options: [.skipsHiddenFiles]
            )
        else {
            searchCache.pruneMissing(keeping: [], since: scan)
            return []
        }

        var candidates: [SearchCandidate] = []
        for case let url as URL in enumerator {
            guard !isCancelled() else { return nil }
            guard let values = try? url.resourceValues(forKeys: resourceKeys),
                values.isRegularFile == true,
                let modificationDate = values.contentModificationDate,
                let fileSize = values.fileSize
            else { continue }
            candidates.append(SearchCandidate(url: url, modificationDate: modificationDate, fileSize: fileSize))
        }
        candidates.sort { $0.modificationDate > $1.modificationDate }

        let decoder = Self.makeDecoder()
        var visited: Set<String> = []
        // 更新日時と createdAt は一致しないため、全候補を軽量検索してから作成日時順で件数を絞る。
        var matches: [(url: URL, createdAt: Date)] = []
        for candidate in candidates {
            // 途中キャンセル時は未訪問エントリを誤って prune しないよう、そのまま終了する。
            guard !isCancelled() else { return nil }
            let key = HistorySearchCache.key(for: candidate.url)
            visited.insert(key)
            let entry: HistorySearchCache.Entry
            switch searchCache.lookupOrBeginLoad(
                key: key,
                modificationDate: candidate.modificationDate,
                fileSize: candidate.fileSize
            ) {
            case .cached(let cached):
                entry = cached
            case .load(let ticket):
                // 読み込み失敗は次回再試行する。破損 JSON は変更されるまでデコードし直さない。
                let loaded = loadSearchEntry(for: candidate, decoder: decoder)
                searchCache.finishLoad(ticket, storing: loaded)
                guard let loaded else { continue }
                entry = loaded
            }

            guard let createdAt = entry.createdAt,
                entry.normalizedText.contains(normalized) || entry.normalizedFileName.contains(normalized)
            else {
                continue
            }
            matches.append((url: candidate.url, createdAt: createdAt))
        }
        // 外部から削除・移動されたファイルのキャッシュエントリを保持し続けない。
        searchCache.pruneMissing(keeping: visited, since: scan)

        return matches.sorted { $0.createdAt > $1.createdAt }
    }

    private struct SearchCandidate {
        let url: URL
        let modificationDate: Date
        let fileSize: Int
    }

    /// 読み込めない場合だけ nil を返す。デコードできない JSON は一致しないエントリとして返し、キャッシュさせる。
    private func loadSearchEntry(
        for candidate: SearchCandidate,
        decoder: JSONDecoder
    ) -> HistorySearchCache.Entry? {
        guard let data = try? searchDataLoader(candidate.url) else { return nil }
        let document = try? decoder.decode(SearchDocument.self, from: data)
        return HistorySearchCache.Entry(
            modificationDate: candidate.modificationDate,
            fileSize: candidate.fileSize,
            createdAt: document?.createdAt,
            normalizedText: document?.fullText.lowercased() ?? "",
            normalizedFileName: document?.sourceFileName.lowercased() ?? ""
        )
    }

    func delete(_ transcript: Transcript) {
        let url = historyURL(for: transcript)
        Self.withMetadataLock {
            try? fileManager.removeItem(at: url)
            try? fileManager.removeItem(at: recentMetadataURL(for: url))
        }
        // 削除後に無効化する。削除前に読み込みを始めた検索の結果はキャッシュへ登録されない。
        searchCache.invalidate(url)
    }

    // MARK: - Crash recovery (temporary transcripts)

    /// クラッシュ復旧用に一時的な Transcript を保存する。
    func saveTemporary(_ transcript: Transcript) throws {
        try writeTemporary(encode(transcript))
    }

    /// クラッシュ復旧用の一時 Transcript を読み込む。なければ nil。
    func loadTemporary() -> Transcript? {
        loadTranscript(at: recoveryURL, using: { try Data(contentsOf: $0) })
    }

    /// クラッシュ復旧用の一時 Transcript を削除する。
    func clearTemporary() {
        try? fileManager.removeItem(at: recoveryURL)
    }
}

extension HistoryStore: TranscriptHistoryStoring {}

extension HistoryStore: TranscriptSearching {
    func search(query: String) -> [Transcript] {
        search(query: query, limit: 50, isCancelled: { Task.isCancelled })
    }
}
