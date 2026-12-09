import Foundation

/// entries は必ず lock の内側で参照・更新する。HistoryStore のコピー間でも共有する。
/// 件数・バイト数の両方で上限を設け、超過時は最も古く参照されたエントリ（LRU）から破棄する。
// architecture-exempt: ARCH-CONC-003 — 全可変状態は lock (NSLock) の内側のみで参照・更新される封じ込め点
final class HistorySearchCache: @unchecked Sendable {
    let lock = NSLock()
    private let maxEntries: Int
    private let maxBytes: Int
    private var entries: [String: Entry] = [:]
    private var accessTicks: [String: UInt64] = [:]
    private var nextTick: UInt64 = 0
    private var totalBytes = 0

    init(maxEntries: Int, maxBytes: Int) {
        self.maxEntries = max(0, maxEntries)
        self.maxBytes = max(0, maxBytes)
    }

    var entryCount: Int {
        lock.lock()
        defer { lock.unlock() }
        return entries.count
    }

    var currentBytes: Int {
        lock.lock()
        defer { lock.unlock() }
        return totalBytes
    }

    // enumerator が返す URL と save/delete で組み立てる URL は、同じファイルでも
    // 基準 URL が異なり得る。登録・参照・無効化には同じ絶対パスを使う。
    static func key(for url: URL) -> String {
        url.standardizedFileURL.path
    }

    struct Entry {
        let modificationDate: Date
        let fileSize: Int
        let createdAt: Date?
        let normalizedText: String
        let normalizedFileName: String
        let estimatedBytes: Int

        init(
            modificationDate: Date,
            fileSize: Int,
            createdAt: Date?,
            normalizedText: String,
            normalizedFileName: String
        ) {
            self.modificationDate = modificationDate
            self.fileSize = fileSize
            self.createdAt = createdAt
            self.normalizedText = normalizedText
            self.normalizedFileName = normalizedFileName
            self.estimatedBytes = normalizedText.utf8.count + normalizedFileName.utf8.count + 64
        }
    }

    func lookupLocked(key: String, modificationDate: Date, fileSize: Int) -> Entry? {
        guard let cached = entries[key],
            cached.modificationDate == modificationDate,
            cached.fileSize == fileSize
        else {
            return nil
        }
        nextTick += 1
        accessTicks[key] = nextTick
        return cached
    }

    func storeLocked(_ entry: Entry, forKey key: String) {
        removeLocked(forKey: key)
        guard maxEntries > 0, entry.estimatedBytes <= maxBytes else {
            return
        }
        entries[key] = entry
        totalBytes += entry.estimatedBytes
        nextTick += 1
        accessTicks[key] = nextTick
        evictIfNeededLocked()
    }

    func removeLocked(forKey key: String) {
        if let removed = entries.removeValue(forKey: key) {
            totalBytes = max(0, totalBytes - removed.estimatedBytes)
        }
        accessTicks.removeValue(forKey: key)
    }

    func removeAllLocked() {
        entries.removeAll()
        accessTicks.removeAll()
        totalBytes = 0
    }

    func pruneMissingLocked(keeping visited: Set<String>) {
        for key in Array(entries.keys) where !visited.contains(key) {
            removeLocked(forKey: key)
        }
    }

    private func evictIfNeededLocked() {
        while entries.count > maxEntries || totalBytes > maxBytes {
            guard let lruKey = accessTicks.min(by: { $0.value < $1.value })?.key else {
                break
            }
            removeLocked(forKey: lruKey)
        }
    }

    func invalidate(_ url: URL) {
        lock.lock()
        defer { lock.unlock() }
        removeLocked(forKey: Self.key(for: url))
    }
}
