import Foundation

enum AppDirectories {
    static var applicationSupport: URL {
        let url = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first!
        return url.appendingPathComponent("LocalTranscriber", isDirectory: true)
    }

    static var modelsDirectory: URL {
        applicationSupport.appendingPathComponent(AppConfig.shared.modelsDirectoryName, isDirectory: true)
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

    /// 隠しファイルを含む、指定ディレクトリ配下の通常ファイルの合計サイズ（バイト）を計算する。
    static func directorySize(of directory: URL) -> Int64 {
        let keys: Set<URLResourceKey> = [.fileSizeKey, .isRegularFileKey]
        guard let enumerator = FileManager.default.enumerator(
            at: directory,
            includingPropertiesForKeys: Array(keys),
            options: []
        ) else { return 0 }

        var total: Int64 = 0
        for case let url as URL in enumerator {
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
        guard let entries = try? FileManager.default.contentsOfDirectory(
            at: directory,
            includingPropertiesForKeys: nil,
            options: []
        ) else { return false }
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

    /// 以前の途中本文チェックポイントと同じ既存ディレクトリを、一時音声チャンク専用に再利用する。
    /// 文字起こし本文は保存せず、起動時と設定画面のクリア操作で残存物を削除する。
    static var checkpointDirectory: URL {
        applicationSupport.appendingPathComponent("Checkpoints", isDirectory: true)
    }

    /// 旧版の途中本文チェックポイントと、クラッシュ時に残った音声チャンクを削除する。
    /// 文字起こし中に呼ばないこと。アプリ起動時に使用し、Settings からも同じディレクトリを空にできる。
    @discardableResult
    static func cleanupTransientCheckpointData(directory: URL = checkpointDirectory) -> Bool {
        do {
            try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        } catch {
            return false
        }
        return clearDirectory(directory)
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
            checkpointDirectory,
        ]
        for directory in directories {
            try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        }
    }
}
