import Foundation

/// 可変状態は必ず condition の内側で参照・更新する。HistoryStore のコピー間でも共有する。
/// 件数・バイト数の両方で上限を設け、超過時は最も古く参照されたエントリ（LRU）から破棄する。
/// ファイルの列挙・読み込み・デコードは呼び出し側がロック外で行い、ここでのロック区間はキャッシュ操作だけに限る。
// architecture-exempt: ARCH-CONC-003 — 全可変状態は condition (NSCondition) の内側のみで参照・更新される封じ込め点
final class HistorySearchCache: @unchecked Sendable {
    private let condition = NSCondition()
    private let maxEntries: Int
    private let maxBytes: Int
    private var entries: [String: Entry] = [:]
    private var accessTicks: [String: UInt64] = [:]
    private var nextTick: UInt64 = 0
    private var totalBytes = 0
    /// invalidate のたびに進める。読み込み中に保存・削除されたファイルの古い内容を登録しないために使う。
    private var invalidationCount: UInt64 = 0
    /// ロック外で読み込み・デコード中のキー。並行する検索が同じファイルを重複して読まないようにする。
    private var loadingKeys: Set<String> = []

    init(maxEntries: Int, maxBytes: Int) {
        self.maxEntries = max(0, maxEntries)
        self.maxBytes = max(0, maxBytes)
    }

    var entryCount: Int {
        condition.lock()
        defer { condition.unlock() }
        return entries.count
    }

    var currentBytes: Int {
        condition.lock()
        defer { condition.unlock() }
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

    /// 走査開始時点の目印。prune で、走査開始後に他の検索が登録・参照したエントリを残すために使う。
    struct ScanMarker {
        fileprivate let tick: UInt64
    }

    /// ロック外で読み込んだ結果を登録する権利。取得した検索は必ず finishLoad で返却する。
    struct LoadTicket {
        fileprivate let key: String
        fileprivate let invalidationCount: UInt64
    }

    enum Lookup {
        case cached(Entry)
        case load(LoadTicket)
    }

    func beginScan() -> ScanMarker {
        condition.lock()
        defer { condition.unlock() }
        return ScanMarker(tick: nextTick)
    }

    /// 更新日時・サイズが一致するエントリを返し、無ければ読み込み権を返す。
    /// 同じキーを他の検索が読み込み中なら、その 1 件の完了を待って結果を再利用する（走査全体は待たない）。
    func lookupOrBeginLoad(key: String, modificationDate: Date, fileSize: Int) -> Lookup {
        condition.lock()
        defer { condition.unlock() }
        while true {
            if let cached = lookupLocked(key: key, modificationDate: modificationDate, fileSize: fileSize) {
                return .cached(cached)
            }
            if !loadingKeys.contains(key) {
                loadingKeys.insert(key)
                return .load(LoadTicket(key: key, invalidationCount: invalidationCount))
            }
            condition.wait()
        }
    }

    /// 読み込み権を返却し、結果を登録する。entry が nil（読み込み失敗）なら次回再試行するため登録を外す。
    /// 読み込み権の取得後に invalidate された場合、ロック外で読んだ内容は保存・削除前のものであり得るため登録しない。
    func finishLoad(_ ticket: LoadTicket, storing entry: Entry?) {
        condition.lock()
        defer { condition.unlock() }
        loadingKeys.remove(ticket.key)
        condition.broadcast()
        guard let entry else {
            removeLocked(forKey: ticket.key)
            return
        }
        guard ticket.invalidationCount == invalidationCount else { return }
        storeLocked(entry, forKey: ticket.key)
    }

    /// 走査で見つからなかったファイルのエントリを破棄する。
    /// 走査開始後に他の検索が登録・参照したエントリは、この走査より新しい列挙に基づくため残す。
    func pruneMissing(keeping visited: Set<String>, since marker: ScanMarker) {
        condition.lock()
        defer { condition.unlock() }
        let staleKeys = entries.keys.filter { key in
            !visited.contains(key) && accessTicks[key, default: 0] <= marker.tick
        }
        for key in staleKeys {
            removeLocked(forKey: key)
        }
    }

    func invalidate(_ url: URL) {
        condition.lock()
        defer { condition.unlock() }
        invalidationCount &+= 1
        removeLocked(forKey: Self.key(for: url))
    }

    private func lookupLocked(key: String, modificationDate: Date, fileSize: Int) -> Entry? {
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

    private func storeLocked(_ entry: Entry, forKey key: String) {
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

    private func removeLocked(forKey key: String) {
        if let removed = entries.removeValue(forKey: key) {
            totalBytes = max(0, totalBytes - removed.estimatedBytes)
        }
        accessTicks.removeValue(forKey: key)
    }

    private func evictIfNeededLocked() {
        while entries.count > maxEntries || totalBytes > maxBytes {
            guard let lruKey = accessTicks.min(by: { $0.value < $1.value })?.key else {
                break
            }
            removeLocked(forKey: lruKey)
        }
    }
}
