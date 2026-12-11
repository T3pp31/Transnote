import Foundation

/// Presentation/Application 層が必要とする最小限の音声ファイル検証ポート。
protocol AudioFileValidating: Sendable {
    var supportedExtensions: [String] { get }

    func validate(url: URL, preferredFileName: String?) throws -> AudioFileInfo
}

/// 音声ファイルの取り込みと失敗時クリーンアップを提供するポート。
protocol AudioImporting: Sendable {
    var importsRoot: URL { get }

    func importFile(from sourceURL: URL, preferredFileName: String?) throws -> URL
    func removeFileIfExists(_ url: URL) throws
    func removeFileIfExistsIfFailed(_ url: URL)
}

/// Transcript のファイル書き出しを提供するポート。
protocol TranscriptExporting: Sendable {
    func write(transcript: Transcript, format: ExportFormat, to url: URL) throws
}

/// モデルの存在確認と使用量取得を提供するポート。
protocol ModelAvailabilityChecking: Sendable {
    func isDownloaded(whisperKitModelName: String) -> Bool
    func diskUsage(whisperKitModelName: String) -> Int64
}

/// モデルのダウンロードと削除を提供するポート。
protocol ModelDownloading: Sendable {
    func downloadIfNeeded(
        whisperKitModelName: String,
        modelDisplayName: String?,
        progressHandler: (@Sendable (TranscriptionProgressUpdate) -> Void)?
    ) async throws -> URL

    func deleteModel(whisperKitModelName: String) throws
}

/// 復旧データを含む履歴保存を提供するポート。
protocol TranscriptHistoryStoring: Sendable {
    func saveWithTemporary(_ transcript: Transcript) throws
    func loadTemporary() -> Transcript?
    func clearTemporary()
}

/// 履歴の検索を提供するポート。同期 I/O は呼び出し側が MainActor 外で実行する。
protocol TranscriptSearching: Sendable {
    func search(query: String) -> [Transcript]
}

/// アプリ管理ディレクトリの容量計測とクリアを提供するポート。
enum AppStorageCategory: Sendable, CaseIterable {
    case imports
    case models
    case transientAudio
}

protocol AppStorageManaging: Sendable {
    /// キャンセルで完全な計測値を得られなかった場合は nil を返す。
    func sizeBytes(of category: AppStorageCategory) async -> Int64?
    func clear(_ category: AppStorageCategory) async -> Bool
}

/// security-scoped bookmark と export 先アクセスを提供するポート。
protocol SecurityScopedFileAccessing: Sendable {
    func beginAccess(url: URL) throws
    func endAccess(url: URL)
    func loadLastExportDirectory() -> URL?
    func saveLastExportDirectoryBookmark(for url: URL)
}

/// 音声再生を提供するポート。UI 状態と同期するため MainActor に隔離する。
@MainActor
protocol AudioPlaying: AnyObject {
    var onPlaybackTimeUpdate: ((TimeInterval, TimeInterval) -> Void)? { get set }
    var loadedURL: URL? { get }

    func load(url: URL)
    func playSegment(start: TimeInterval, end: TimeInterval, onFinished: (() -> Void)?)
    func pause()
    func resume()
    func stop()
}

/// 音声ファイルの長さ取得を提供するポート。
protocol AudioDurationLoading: Sendable {
    func duration(of url: URL) async throws -> TimeInterval
}

/// Save panel の表示を提供するポート。ファイル形式は拡張子だけを渡し、UIKit/AppKit 型へ依存しない。
@MainActor
protocol SavePanelPresenting {
    func presentSavePanel(defaultFileName: String, allowedFileExtensions: [String], initialDirectoryURL: URL?) -> URL?
}

/// アップデート確認を提供するポート。
protocol UpdateChecking: Sendable {
    func checkForUpdate() async -> UpdateOffer?
}

/// 時間経過を提供するポート。debounce・retry・auto-dismiss のタイミングをテストで決定化するために使う。
/// 製品コードで生の sleep を直接呼ばず、この port を注入する。
protocol SleepClock: Sendable {
    func sleep(nanoseconds: UInt64) async throws
}

/// OS のユーザー可視操作を提供するポート。
@MainActor
protocol SystemActionPerforming: Sendable {
    func copyText(_ text: String)
    func open(_ url: URL)
    func revealFile(at url: URL)
}
