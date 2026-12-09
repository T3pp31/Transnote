import XCTest

@testable import LocalTranscriber

final class TranscriptModelTests: XCTestCase {

    // MARK: - AppConfig / AppSettings (#245)

    // MARK: - History store (#213)

    func historyURL(for transcript: Transcript, in root: URL) -> URL {
        root.appendingPathComponent("\(transcript.id.uuidString).json")
    }

    func recentMetadataURL(for url: URL) -> URL {
        url.deletingLastPathComponent().appendingPathComponent(".\(url.lastPathComponent).recent-v1.json")
    }

    func writeHistoryTranscript(_ transcript: Transcript, at url: URL) throws {
        let encoder = JSONEncoder()
        encoder.dateEncodingStrategy = .iso8601
        try encoder.encode(transcript).write(to: url, options: .atomic)
    }

    // MARK: - Bounded LRU search cache & lazy full decode (#820)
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
func historyFilePath(_ url: URL) -> String {
    url.resolvingSymlinksInPath().standardizedFileURL.path
}

final class HistoryTranscriptReadProbe: @unchecked Sendable {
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
