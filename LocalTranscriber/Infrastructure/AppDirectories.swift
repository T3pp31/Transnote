import Foundation

enum AppDirectories {
    static let uiTestDataRootKey = "uiTestDataRoot"
    static let uiTestDataRootDirectoryName = "LocalTranscriberUITest"

    static var applicationSupport: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        #if DEBUG
            return applicationSupportRoot(
                baseURL: url,
                useUITestDataRoot: UserDefaults.standard.bool(forKey: uiTestDataRootKey)
            )
        #else
            return applicationSupportRoot(baseURL: url, useUITestDataRoot: false)
        #endif
    }

    static func applicationSupportRoot(baseURL: URL, useUITestDataRoot: Bool) -> URL {
        #if DEBUG
            if useUITestDataRoot {
                return baseURL.appendingPathComponent(uiTestDataRootDirectoryName, isDirectory: true)
            }
        #endif
        return baseURL.appendingPathComponent("LocalTranscriber", isDirectory: true)
    }

    static var modelsDirectory: URL {
        modelsDirectory(named: AppConfig.defaultModelsDirectoryName)
    }

    static func modelsDirectory(named directoryName: String) -> URL {
        applicationSupport.appendingPathComponent(directoryName, isDirectory: true)
    }

    static var exportsDirectory: URL {
        applicationSupport.appendingPathComponent("Exports", isDirectory: true)
    }

    static var importsDirectory: URL {
        applicationSupport.appendingPathComponent("Imports", isDirectory: true)
    }

    static var dropStagingDirectory: URL {
        applicationSupport.appendingPathComponent("DropStaging", isDirectory: true)
    }

    static var historyDirectory: URL {
        applicationSupport.appendingPathComponent("History", isDirectory: true)
    }

    /// 指定ディレクトリ配下の通常ファイルの合計サイズ（バイト）を計算する。既定では隠しファイルも含める。
    /// キャンセルされた場合は部分値ではなく nil を返し、呼び出し側が未計測と完了を区別できるようにする。
    static func directorySize(
        of directory: URL,
        isCancelled: () -> Bool = { Task.isCancelled },
        skipsHiddenFiles: Bool = false,
        fileManager: FileManager = .default
    ) -> Int64? {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isRegularFileKey]
        let options: FileManager.DirectoryEnumerationOptions = skipsHiddenFiles ? [.skipsHiddenFiles] : []
        guard
            let enumerator = fileManager.enumerator(
                at: directory,
                includingPropertiesForKeys: Array(keys),
                options: options
            )
        else { return 0 }

        var total: Int64 = 0
        for case let url as URL in enumerator {
            // 再計算で古い走査がキャンセルされたら、結果を使わなくても列挙I/Oを続けない。
            if isCancelled() { return nil }
            let values = try? url.resourceValues(forKeys: keys)
            guard values?.isRegularFile == true else { continue }
            total += Int64(values?.fileSize ?? 0)
        }
        return total
    }

    /// 指定ディレクトリ配下のファイルを削除し、空のディレクトリを残す。
    /// 失敗したエントリがある場合、または一覧取得に失敗した場合は false を返す。
    @discardableResult
    static func clearDirectory(_ directory: URL) -> Bool {
        let directory = normalizedFileURL(directory)
        // ルート自体が symlink の場合はリンク先を列挙・削除せず、symlink だけを除去して実ディレクトリへ置き換える。
        if isSymbolicLink(directory) {
            return replaceSymbolicLinkWithDirectory(directory)
        }
        guard
            let entries = try? FileManager.default.contentsOfDirectory(
                at: directory,
                includingPropertiesForKeys: nil,
                options: []
            )
        else { return false }
        for entry in entries {
            do {
                try FileManager.default.removeItem(at: entry)
            } catch {
                return false
            }
        }
        return true
    }

    static var tempTranscriptsDirectory: URL {
        applicationSupport.appendingPathComponent("TempTranscripts", isDirectory: true)
    }

    /// 旧版が途中本文チェックポイントを保存していたディレクトリ。
    /// 現行版では書き込まず、起動時の移行 cleanup の対象としてだけ参照する。
    static var legacyCheckpointDirectory: URL {
        applicationSupport.appendingPathComponent("Checkpoints", isDirectory: true)
    }

    /// 長時間音声の分割処理が使う一時ディレクトリ。文字起こし本文は保存しない。
    static var transientAudioDirectory: URL {
        applicationSupport.appendingPathComponent("TemporaryAudio", isDirectory: true)
    }

    /// 旧版の途中本文チェックポイントを削除し、現行版では使用しないディレクトリ自体も除去する。
    @discardableResult
    static func cleanupLegacyCheckpointData(directory: URL = legacyCheckpointDirectory) -> Bool {
        let directory = normalizedFileURL(directory)
        if isSymbolicLink(directory) {
            do {
                try FileManager.default.removeItem(at: directory)
                return true
            } catch {
                return false
            }
        }
        var isDirectory: ObjCBool = false
        guard FileManager.default.fileExists(atPath: directory.path, isDirectory: &isDirectory) else {
            return true
        }
        guard isDirectory.boolValue, clearDirectory(directory) else { return false }
        do {
            try FileManager.default.removeItem(at: directory)
            return true
        } catch {
            return false
        }
    }

    /// クラッシュ時に残った音声チャンクを削除する。文字起こし中に呼ばないこと。
    /// アプリ起動時に使用し、Settings からも同じディレクトリを空にできる。
    @discardableResult
    static func cleanupTransientAudioData(directory: URL = transientAudioDirectory) -> Bool {
        let directory = normalizedFileURL(directory)
        guard replaceSymbolicLinkWithDirectory(directory) else { return false }
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return false
        }
        return clearDirectory(directory)
    }

    private static func normalizedFileURL(_ url: URL) -> URL {
        var path = url.path
        while path.count > 1, path.hasSuffix("/") {
            path.removeLast()
        }
        return URL(fileURLWithPath: path, isDirectory: false)
    }

    /// ルート自体が symlink の場合だけ、リンク先を辿らず symlink を実ディレクトリへ置き換える。
    private static func replaceSymbolicLinkWithDirectory(_ directory: URL) -> Bool {
        guard isSymbolicLink(directory) else { return true }
        do {
            try FileManager.default.removeItem(at: directory)
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
            return true
        } catch {
            return false
        }
    }

    private static func isSymbolicLink(_ url: URL) -> Bool {
        (try? FileManager.default.destinationOfSymbolicLink(atPath: url.path)) != nil
    }

    static func ensureDirectoriesExist() {
        let directories = [
            applicationSupport,
            modelsDirectory,
            exportsDirectory,
            importsDirectory,
            dropStagingDirectory,
            historyDirectory,
            tempTranscriptsDirectory,
            transientAudioDirectory,
        ]
        for directory in directories {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }
}
