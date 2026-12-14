import Foundation

// architecture-exempt: ARCH-CONC-003 — Foundation の FileManager は非 Sendable であり、キャッシュ状態は cacheLock で排他制御する封じ込め点
final class ModelAvailabilityService: @unchecked Sendable {
    private let modelsRoot: URL
    private let fileManager: FileManager
    private let directoryScanner: (@Sendable (Bool) -> [URL])?
    private let now: @Sendable () -> Date

    // 毎回の再帰走査を避けるためのインメモリインデックス。
    // モデルフォルダが変わった場合に備え、TTL（30秒）で再構築する。
    private let cacheLock = NSLock()
    private var cachedIndex: IndexEntry?
    private var cacheGeneration: UInt64 = 0

    private struct IndexEntry {
        let timestamp: Date
        let directories: [URL]
    }

    private static let requiredModelNames = ["MelSpectrogram", "AudioEncoder", "TextDecoder"]

    /// - Parameter directoryScanner: 走査と無効化の競合を検証するための差し替え。nil は通常のファイル走査を使う。
    init(
        modelsRoot: URL = AppDirectories.modelsDirectory,
        fileManager: FileManager = .default,
        directoryScanner: (@Sendable (Bool) -> [URL])? = nil,
        now: @escaping @Sendable () -> Date = Date.init
    ) {
        self.modelsRoot = modelsRoot
        self.fileManager = fileManager
        self.directoryScanner = directoryScanner
        self.now = now
    }

    func isDownloaded(whisperKitModelName: String) -> Bool {
        modelFolder(for: whisperKitModelName) != nil
    }

    func modelFolder(for whisperKitModelName: String) -> URL? {
        guard fileManager.fileExists(atPath: modelsRoot.path) else { return nil }

        var bestMatch: URL?
        var bestScore = -1
        var candidateCount = 0

        for url in variantDirectories(named: whisperKitModelName) {
            guard hasRequiredModelFilesDirectly(in: url) else { continue }

            let score = matchScore(for: url, whisperKitModelName: whisperKitModelName)
            if score > bestScore {
                bestScore = score
                bestMatch = url
                candidateCount = 1
            } else if score == bestScore, let current = bestMatch {
                candidateCount += 1
                // 同スコア時は更新日時が新しい方を優先し、同一日時は名前→パスの昇順で決定的に決める
                if isPreferredOver(url, current: current) {
                    bestMatch = url
                }
            }
        }

        if let bestMatch, candidateCount > 1 {
            AppLogger.info(
                "複数のモデルフォルダを検出したため候補 \(candidateCount) 件のうち '\(bestMatch.lastPathComponent)' を選択しました（スコア: \(bestScore)）"
            )
        }

        return bestMatch
    }

    /// variant 名に一致するディレクトリを再帰的に列挙する（ファイルの存在・サイズ検証は行わない）。
    /// ダウンロード失敗時のクリーンアップで、ダウンロード前に存在したフォルダを特定するために使う。
    /// - Parameter includingHidden: `true` のとき HuggingFace の `.cache` 等も列挙する。
    ///   モデル選択では不完全なステージング領域を除外し、失敗時クリーンアップでは残渣を消せるよう含める。
    func variantDirectories(named whisperKitModelName: String, includingHidden: Bool = false) -> [URL] {
        // 初回またはTTL経過時のみ再帰走査し、以後はキャッシュを利用する。
        // includingHidden はダウンロード失敗時のクリーンアップで必要になるため、
        // その場合はキャッシュを無視して直接走査する。
        let allDirectories: [URL]
        if includingHidden {
            allDirectories = scanVariantDirectories(includingHidden: true)
        } else {
            cacheLock.lock()
            let cached = cachedIndex
            let generation = cacheGeneration
            cacheLock.unlock()
            let currentTime = now()
            if let cached, currentTime.timeIntervalSince(cached.timestamp) < 30 {
                allDirectories = cached.directories
            } else {
                allDirectories = scanVariantDirectories(includingHidden: false)
                cacheLock.lock()
                // 走査中に無効化された場合、古い結果でキャッシュを復活・上書きしない。
                if generation == cacheGeneration {
                    cachedIndex = IndexEntry(timestamp: now(), directories: allDirectories)
                }
                cacheLock.unlock()
            }
        }

        return allDirectories.filter { matchesVariant(url: $0, whisperKitModelName: whisperKitModelName) }
    }

    /// モデル追加・削除後にキャッシュを破棄し、次回は再走査させる。
    func invalidateCache() {
        cacheLock.lock()
        cacheGeneration &+= 1
        cachedIndex = nil
        cacheLock.unlock()
    }

    /// モデルルート以下を再帰走査してバリアント候補ディレクトリを返す（キャッシュ用）。
    private func scanVariantDirectories(includingHidden: Bool) -> [URL] {
        if let directoryScanner {
            return directoryScanner(includingHidden)
        }
        guard fileManager.fileExists(atPath: modelsRoot.path) else { return [] }

        guard
            let enumerator = fileManager.enumerator(
                at: modelsRoot,
                includingPropertiesForKeys: [.isDirectoryKey, .contentModificationDateKey]
            )
        else {
            return []
        }

        return enumerator.compactMap { object in
            guard let url = object as? URL else { return nil }
            guard isDirectory(url) else { return nil }
            if !includingHidden, hasHiddenPathComponent(url) { return nil }
            return url
        }
    }

    func validateModelFolder(_ folder: URL) -> Bool {
        hasRequiredModelFilesDirectly(in: folder)
    }

    /// 指定モデルの使用ディスク容量（バイト）を返す。未ダウンロードの場合は 0。
    func diskUsage(whisperKitModelName: String) -> Int64 {
        guard let folder = modelFolder(for: whisperKitModelName) else { return 0 }
        return directorySize(in: folder)
    }

    private func isDirectory(_ url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return false
        }
        return isDirectory.boolValue
    }

    /// HuggingFace のダウンロードステージング領域（.cache 等）に当たる隠しパスかどうかを判定する。
    private func hasHiddenPathComponent(_ url: URL) -> Bool {
        url.pathComponents.contains { $0.hasPrefix(".") }
    }

    private func matchesVariant(url: URL, whisperKitModelName: String) -> Bool {
        let folderName = url.lastPathComponent.lowercased()
        let variant = whisperKitModelName.lowercased()

        if folderName == variant || folderName == "openai_whisper-\(variant)" {
            return true
        }

        return folderName.hasSuffix("-\(variant)")
    }

    private func matchScore(for url: URL, whisperKitModelName: String) -> Int {
        let folderName = url.lastPathComponent.lowercased()
        let variant = whisperKitModelName.lowercased()

        if folderName == variant {
            return 100
        }

        if folderName == "openai_whisper-\(variant)" {
            return 90
        }

        if folderName.hasSuffix("-\(variant)") {
            return 80
        }

        return 0
    }

    /// 同スコアの候補同士の比較。更新日時が新しい方を優先し、同一日時は名前、
    /// さらに同一名なら正規化パスの昇順で決定的に決める。
    /// 更新日時を取得できない場合も名前→パスで比較し、列挙順に依存しない。
    private func isPreferredOver(_ newCandidate: URL, current: URL) -> Bool {
        let newDate = modificationDate(of: newCandidate)
        let currentDate = modificationDate(of: current)

        if let newDate, let currentDate, newDate != currentDate {
            return newDate > currentDate
        }

        let newName = newCandidate.lastPathComponent
        let currentName = current.lastPathComponent
        if newName != currentName {
            return newName < currentName
        }

        return newCandidate.standardizedFileURL.path < current.standardizedFileURL.path
    }

    private func modificationDate(of url: URL) -> Date? {
        (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    /// WhisperKit は modelFolder 直下の .mlmodelc を参照するため、再帰検索は使わない。
    /// 途中失敗で 0バイトのまま残ったファイルは「不完全」としてダウンロード済みとみなさない。
    private func hasRequiredModelFilesDirectly(in folder: URL) -> Bool {
        Self.requiredModelNames.allSatisfy { name in
            let compiled = folder.appendingPathComponent("\(name).mlmodelc")
            let package = folder.appendingPathComponent("\(name).mlpackage")
            return isValidModelFile(at: compiled)
                || isValidModelFile(at: package)
        }
    }

    /// モデルファイルが存在し、かつ中身がある（＝正常にダウンロードされた）かどうかを返す。
    /// - `.mlmodelc` / `.mlpackage` はファイルの場合もディレクトリ（バンドル）の場合もある。
    /// - ファイルは 0 バイトなら不完全。ディレクトリは inode サイズが常に 0 超のため、
    ///   子エントリが 1 つ以上あることまで確認する。
    private func isValidModelFile(at url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory) else {
            return false
        }

        if isDirectory.boolValue {
            // コンパイル済みモデル（.mlmodelc）は coremldata.bin または model.mil を、
            // .mlpackage は Data/com.apple.CoreML/Model.mil を持つ。単なる空ディレクトリでは不十分。
            let coreMLBinary = url.appendingPathComponent("coremldata.bin")
            let milFile = url.appendingPathComponent("model.mil")
            let packageMil = url.appendingPathComponent("Data").appendingPathComponent("com.apple.CoreML")
                .appendingPathComponent("Model.mil")
            let hasCoreMLPayload =
                isNonEmptyFile(at: coreMLBinary)
                || isNonEmptyFile(at: milFile)
                || isNonEmptyFile(at: packageMil)

            // Web 上の一般モデルは .mlpackage でなく .mlmodelc 中心だが、いずれの場合も
            // 中身の実体（128KB 以上）を持つことを要求する。
            guard hasCoreMLPayload, directorySize(in: url) > 128 * 1024 else {
                return false
            }
            return true
        }

        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path) else { return false }
        let size = attributes[.size] as? NSNumber
        return (size?.intValue ?? -1) > 0
    }

    private func isNonEmptyFile(at url: URL) -> Bool {
        var isDirectory: ObjCBool = false
        guard fileManager.fileExists(atPath: url.path, isDirectory: &isDirectory), !isDirectory.boolValue else {
            return false
        }
        guard let attributes = try? fileManager.attributesOfItem(atPath: url.path) else { return false }
        return (attributes[.size] as? NSNumber)?.intValue ?? -1 > 0
    }

    /// ディレクトリ配下の合計サイズをバイトで返す（整合性検証の補助）。
    private func directorySize(in directory: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.isRegularFileKey, .fileSizeKey]
        guard
            let enumerator = fileManager.enumerator(
                at: directory,
                includingPropertiesForKeys: Array(keys),
                options: [.skipsHiddenFiles]
            )
        else { return 0 }
        var total: Int64 = 0
        for case let url as URL in enumerator {
            guard let values = try? url.resourceValues(forKeys: keys),
                values.isRegularFile == true
            else { continue }
            total += Int64(values.fileSize ?? 0)
        }
        return total
    }
}

extension ModelAvailabilityService: ModelAvailabilityChecking {}
