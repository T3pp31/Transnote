import Foundation
import WhisperKit

struct ModelDownloadService: Sendable {
    typealias ModelDownloader =
        @Sendable (
            _ variant: String,
            _ downloadBase: URL,
            _ progressCallback: @escaping (Progress) -> Void
        ) async throws -> URL
    typealias ModelIntegrityVerifier =
        @Sendable (
            _ variant: String,
            _ downloadedFolder: URL
        ) async throws -> Void

    private let modelsRoot: URL
    private let modelAvailability: ModelAvailabilityService
    private let fileManager: FileManager
    private let downloadModel: ModelDownloader
    private let verifyModelIntegrity: ModelIntegrityVerifier
    private let retryDelayNanoseconds: @Sendable (Int) -> UInt64
    private let sleepClock: any SleepClock

    init(
        modelsRoot: URL = AppDirectories.modelsDirectory,
        modelAvailability: ModelAvailabilityService? = nil,
        fileManager: FileManager = .default,
        downloadModel: @escaping ModelDownloader = { variant, downloadBase, progressCallback in
            try await WhisperKit.download(
                variant: variant,
                downloadBase: downloadBase,
                progressCallback: progressCallback
            )
        },
        verifyModelIntegrity: @escaping ModelIntegrityVerifier = { variant, downloadedFolder in
            try await ModelIntegrityValidator.validateAsync(
                whisperKitModelName: variant,
                downloadedFolder: downloadedFolder
            )
        },
        retryDelayNanoseconds: @escaping @Sendable (Int) -> UInt64 = { attempt in
            UInt64(pow(2.0, Double(attempt - 1))) * 1_000_000_000
        },
        sleepClock: any SleepClock
    ) {
        self.modelsRoot = modelsRoot
        self.modelAvailability = modelAvailability ?? ModelAvailabilityService(modelsRoot: modelsRoot)
        self.fileManager = fileManager
        self.downloadModel = downloadModel
        self.verifyModelIntegrity = verifyModelIntegrity
        self.retryDelayNanoseconds = retryDelayNanoseconds
        self.sleepClock = sleepClock
    }

    /// 注入された検証実装でモデルフォルダの整合性を検証する。
    /// ダウンロード境界とロード境界で同じ検証シームを使うための公開操作。
    func validateModelIntegrity(whisperKitModelName: String, downloadedFolder: URL) async throws {
        try await verifyModelIntegrity(whisperKitModelName, downloadedFolder)
    }

    /// 指定ディレクトリにモデルが存在すればそのパスを返し、なければダウンロードする。
    func downloadIfNeeded(
        whisperKitModelName: String,
        modelDisplayName: String?,
        progressHandler: (@Sendable (TranscriptionProgressUpdate) -> Void)? = nil
    ) async throws -> URL {
        if let existingPath = modelAvailability.modelFolder(for: whisperKitModelName) {
            do {
                try await verifyModelIntegrity(whisperKitModelName, existingPath)
                AppLogger.info(
                    "Model already available at \(existingPath.lastPathComponent)",
                    logger: AppLogger.transcription
                )
                return existingPath
            } catch {
                if error is CancellationError || Task.isCancelled {
                    throw CancellationError()
                }
                AppLogger.error(
                    "Cached model integrity validation failed for \(whisperKitModelName): \(error)",
                    logger: AppLogger.transcription
                )
                do {
                    try fileManager.removeItem(at: existingPath)
                    modelAvailability.invalidateCache()
                } catch {
                    throw AppError.transcriptionFailed(
                        NSLocalizedString(
                            "整合性検証に失敗した既存モデルを削除できませんでした。設定からモデルを削除して再ダウンロードしてください。",
                            comment: "Failed to remove invalid cached model"
                        )
                    )
                }
            }
        }

        return try await download(
            whisperKitModelName: whisperKitModelName,
            modelDisplayName: modelDisplayName,
            progressHandler: progressHandler
        )
    }

    /// モデルダウンロードに必要な空き容量（5GB）を確保できているか検査する。
    /// 不足時は AppError.fileTooLarge ではなく専用エラーで通知する。
    private func ensureEnoughDiskSpace() throws {
        let resourceValues = try? modelsRoot.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        try Self.ensureEnoughDiskSpace(availableCapacity: resourceValues?.volumeAvailableCapacityForImportantUsage)
    }

    /// 実ディスクの状態に依存せず検証できるよう、取得した容量の判定を分離する。
    static func ensureEnoughDiskSpace(availableCapacity: Int64?) throws {
        guard let available = availableCapacity else {
            // 容量を取得できない場合は検査をスキップ（非ブロッキング）
            AppLogger.info("Could not determine free disk space; skipping check", logger: AppLogger.transcription)
            return
        }
        let minimumRequired: Int64 = 5 * 1024 * 1024 * 1024
        if available < minimumRequired {
            AppLogger.error("Insufficient disk space: \(available) bytes available", logger: AppLogger.transcription)
            throw AppError.transcriptionFailed(
                NSLocalizedString(
                    "モデルのダウンロードに必要な空き容量が不足しています。ディスクの空き容量を確認してください。",
                    comment: "Insufficient disk space for model download"
                )
            )
        }
    }

    /// 指定モデルのダウンロード済みフォルダを削除する。
    /// モデルが未ダウンロードの場合は何もしない。
    func deleteModel(whisperKitModelName: String) throws {
        guard let folder = modelAvailability.modelFolder(for: whisperKitModelName) else {
            return
        }
        AppLogger.info("Deleting model folder: \(folder.lastPathComponent)", logger: AppLogger.transcription)
        try fileManager.removeItem(at: folder)
        modelAvailability.invalidateCache()
    }

    private func download(
        whisperKitModelName: String,
        modelDisplayName: String?,
        progressHandler: (@Sendable (TranscriptionProgressUpdate) -> Void)?
    ) async throws -> URL {
        AppDirectories.ensureDirectoriesExist()

        // ダウンロード前に空き容量を検査する（モデル最低サイズの目安として 5GB 未満なら中止）。
        try ensureEnoughDiskSpace()

        AppLogger.info("Downloading model: \(whisperKitModelName)", logger: AppLogger.transcription)
        progressHandler?(
            .make(phase: .downloadingModel, fraction: 0, modelDisplayName: modelDisplayName)
        )

        // WhisperKit.download は throw すると保存先 (modelsRoot) に途中生成されたフォルダが残る。
        // 「ダウンロード前に存在したフォルダ」を控えておき、失敗時は「今回新規に生成されたフォルダ」だけを
        // 削除する（既存モデルを誤って消さないためのセーフガード）。
        let directoriesBeforeDownload = Set(
            modelAvailability.variantDirectories(
                named: whisperKitModelName,
                includingHidden: true
            ).map { $0.path }
        )

        let resumeState =
            directoriesBeforeDownload.isEmpty
            ? nil
            : NSLocalizedString("キャッシュから再開中", comment: "Resuming download")

        // ネットワーク失敗時に指数バックオフで再試行する（最大3回、待機 1s / 2s / 4s）。
        let maxAttempts = 3
        var attempt = 0
        var lastError: Error?
        var downloadedPath: URL?
        while attempt < maxAttempts {
            attempt += 1
            do {
                downloadedPath = try await downloadModel(
                    whisperKitModelName,
                    modelsRoot,
                    { progress in
                        progressHandler?(
                            .make(
                                phase: .downloadingModel,
                                fraction: progress.fractionCompleted,
                                progress: progress,
                                modelDisplayName: modelDisplayName,
                                resumeState: resumeState
                            )
                        )
                    }
                )
                break
            } catch {
                if error is CancellationError || Task.isCancelled {
                    // ユーザーキャンセル時は再試行・クリーンアップを行わない。
                    // 途中キャッシュからの再開を可能にし、直後に再開始されたダウンロードの成果物との削除競合も防ぐ。
                    throw CancellationError()
                }
                lastError = error
                // ネットワーク系エラーのみ再試行する
                guard isRetryableNetworkError(error), attempt < maxAttempts else {
                    cleanUpFailedDownload(
                        whisperKitModelName: whisperKitModelName,
                        directoriesBeforeDownload: directoriesBeforeDownload
                    )
                    throw error
                }
                let delayNanoseconds = retryDelayNanoseconds(attempt)
                AppLogger.info(
                    "Download attempt \(attempt) failed; retrying in \(delayNanoseconds / 1_000_000_000)s: \(error)",
                    logger: AppLogger.transcription
                )
                if delayNanoseconds > 0 {
                    try await sleepClock.sleep(nanoseconds: delayNanoseconds)
                }
            }
        }

        guard let path = downloadedPath else {
            cleanUpFailedDownload(
                whisperKitModelName: whisperKitModelName,
                directoriesBeforeDownload: directoriesBeforeDownload
            )
            throw lastError ?? AppError.transcriptionFailed("モデルのダウンロードに失敗しました。")
        }
        guard modelAvailability.validateModelFolder(path) else {
            cleanUpFailedDownload(
                whisperKitModelName: whisperKitModelName,
                directoriesBeforeDownload: directoriesBeforeDownload
            )
            modelAvailability.invalidateCache()
            throw AppError.transcriptionFailed(
                "モデルのダウンロードは完了しましたが、ファイル構成が不正です: \(path.path)"
            )
        }

        do {
            try await verifyModelIntegrity(whisperKitModelName, path)
        } catch {
            if error is CancellationError || Task.isCancelled {
                // ダウンロード済みファイルは残し、次回ロード時または再ダウンロード時の整合性検証に委ねる。
                throw CancellationError()
            }
            cleanUpFailedDownload(
                whisperKitModelName: whisperKitModelName,
                directoriesBeforeDownload: directoriesBeforeDownload
            )
            modelAvailability.invalidateCache()
            AppLogger.error(
                "Model integrity validation failed for \(whisperKitModelName): \(error)",
                logger: AppLogger.transcription
            )
            throw AppError.transcriptionFailed(
                NSLocalizedString(
                    "ダウンロードしたモデルの整合性検証に失敗しました。配布元のモデル更新にアプリが追従していない可能性があります。アプリの更新を確認してください。",
                    comment: "Downloaded model failed integrity validation"
                )
            )
        }

        AppLogger.info("Downloaded model to \(path.lastPathComponent)", logger: AppLogger.transcription)
        modelAvailability.invalidateCache()
        return path
    }

    /// 再試行すべきネットワーク系エラーかどうかを判定する。
    private func isRetryableNetworkError(_ error: Error) -> Bool {
        if let urlError = error as? URLError {
            switch urlError.code {
            case .timedOut, .cannotConnectToHost, .networkConnectionLost,
                .notConnectedToInternet, .dnsLookupFailed, .resourceUnavailable,
                .cannotFindHost:
                return true
            default:
                return false
            }
        }
        // WhisperKit が投げる汎用エラーのうち、ネットワーク系の文言のみ再試行する
        let description = (error as NSError).localizedDescription.lowercased()
        return description.contains("network")
            || description.contains("connection")
            || description.contains("timeout")
    }

    /// ダウンロード失敗時に、そのダウンロードが新規に生成した variant フォルダ（部分ダウンロード）を削除する。
    /// 削除対象は「事前に存在しなかった」フォルダのみで、既存モデルには影響しない。
    /// テスト容易性のため internal メソッドとして切り出している。
    func cleanUpFailedDownload(
        whisperKitModelName: String,
        directoriesBeforeDownload: Set<String>
    ) {
        for url in modelAvailability.variantDirectories(
            named: whisperKitModelName,
            includingHidden: true
        ) {
            guard !directoriesBeforeDownload.contains(url.path) else { continue }
            AppLogger.info(
                "Removing incomplete model folder after failed download: \(url.lastPathComponent)",
                logger: AppLogger.transcription
            )
            try? fileManager.removeItem(at: url)
        }
        modelAvailability.invalidateCache()
    }
}

extension ModelDownloadService: ModelDownloading {}
