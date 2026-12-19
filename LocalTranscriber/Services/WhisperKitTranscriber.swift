import AVFoundation
import Foundation
import WhisperKit

actor WhisperKitTranscriber: Transcriber {
    var activeTasks: [UUID: Task<Transcript, Error>] = [:]
    var whisperKit: WhisperKit?
    var currentModelName: String?
    var requestedModelName: String?
    var modelPreparationTasks: [String: Task<WhisperKit, Error>] = [:]
    let modelAvailability: ModelAvailabilityService
    let modelDownloadService: ModelDownloadService
    let appConfig: AppConfig

    init(
        modelAvailability: ModelAvailabilityService = ModelAvailabilityService(),
        modelDownloadService: ModelDownloadService? = nil,
        appConfig: AppConfig = AppConfig()
    ) {
        self.modelAvailability = modelAvailability
        self.modelDownloadService =
            modelDownloadService
            ?? ModelDownloadService(modelAvailability: modelAvailability, sleepClock: ContinuousSleepClock())
        self.appConfig = appConfig
    }

    func transcribe(
        _ job: TranscriptionJob,
        progressHandler: (@Sendable (TranscriptionProgressUpdate) -> Void)? = nil
    ) async throws -> Transcript {
        // 同一 WhisperKit インスタンスでの並列 transcribe は禁止する。
        // activeTasks が非空なら新しいジョブを拒否する。
        let alreadyActive = !activeTasks.isEmpty
        guard !alreadyActive else {
            throw AppError.transcriptionFailed(
                NSLocalizedString(
                    "別の文字起こしが実行中のため開始できません。終了を待ってからもう一度お試しください。",
                    comment: "Parallel transcription rejected"
                )
            )
        }

        let task = Task<Transcript, Error> {
            try await self.performTranscription(job: job, progressHandler: progressHandler)
        }

        activeTasks[job.id] = task

        defer {
            activeTasks.removeValue(forKey: job.id)
        }

        return try await task.value
    }

    func cancel(jobID: UUID) async {
        activeTasks[jobID]?.cancel()
    }

    func prewarmModel(modelName: String, modelDisplayName: String?) async {
        do {
            _ = try await prepareWhisperKit(
                modelName: modelName,
                modelDisplayName: modelDisplayName,
                progressHandler: nil
            )
        } catch is CancellationError {
            return
        } catch {
            AppLogger.error(
                "Model prewarm failed for \(modelName): \(error.localizedDescription)",
                logger: AppLogger.transcription
            )
        }
    }

    private func performTranscription(
        job: TranscriptionJob,
        progressHandler: (@Sendable (TranscriptionProgressUpdate) -> Void)?
    ) async throws -> Transcript {
        do {
            try Task.checkCancellation()

            // RTF（Real-Time Factor）計測: 処理時間 / 音声長。
            let measurementStart = Date()
            let audioDuration = try? await AVURLAsset(url: job.audioFileURL).load(.duration).seconds

            progressHandler?(
                .make(phase: .initializing, fraction: 0, modelDisplayName: job.modelDisplayName)
            )

            guard FileManager.default.isReadableFile(atPath: job.audioFileURL.path) else {
                throw AppError.fileAccessDenied
            }

            // フィンガープリントは結果メタデータに必要だが、完了後の直列処理にせず
            // モデル準備・PCM デコード・推論と並行して計算する。
            async let fingerprintValue = AudioFileService.sha256Async(of: job.audioFileURL)

            let whisperKit = try await prepareWhisperKit(
                modelName: job.whisperKitModelName,
                modelDisplayName: job.modelDisplayName,
                progressHandler: progressHandler
            )

            try Task.checkCancellation()

            let decodeOptions = makeDecodingOptions(
                languageID: job.languageID,
                vadEnabled: job.vadEnabled,
                concurrentWorkerCount: job.concurrentWorkerCount,
                temperatureFallbackCount: job.temperatureFallbackCount
            )

            progressHandler?(
                .make(phase: .convertingAudio, fraction: 0, modelDisplayName: job.modelDisplayName)
            )

            // 長時間音声はメモリ上の PCM 範囲で処理する。M4A 再エンコードと
            // WhisperKit 側の再デコードを避け、必要範囲だけを推論直前にデコードする。
            let chunks = try await planAudioPCMChunks(url: job.audioFileURL, chunkDuration: job.chunkDuration)

            // オーバーラップを含む実際のチャンク数で正規化し、両コールバックで同じスケールを使う。
            var currentChunkIndex = 0
            let normalizedOverallProgress: () -> Double = {
                Self.normalizedChunkProgress(
                    chunks: chunks,
                    currentChunkIndex: currentChunkIndex,
                    chunkFraction: whisperKit.progress.fractionCompleted
                )
            }

            let partialTextAccumulator = TranscriptPartialTextAccumulator()
            defer {
                whisperKit.segmentDiscoveryCallback = nil
            }

            var allResults: [TranscriptionResult] = []
            var detectedLanguage: String?
            let totalSeconds: TimeInterval =
                chunks.count > 1
                ? audioDuration ?? Double(chunks.count)
                : Double(chunks.count)

            // チャンク N の推論中に N+1 の PCM デコードを進める。M4A 書き出しより
            // メモリ使用量は増えるが、10分チャンクあたり約38MB（16kHz Float32）に限定される。
            var prefetchTask: Task<[Float], Error>?
            defer { prefetchTask?.cancel() }
            func startPrefetch(index: Int) {
                let chunk = chunks[index]
                prefetchTask = Task {
                    try await Self.loadPCMSamples(url: job.audioFileURL, chunk: chunk)
                }
            }
            startPrefetch(index: 0)

            for (index, chunk) in chunks.enumerated() {
                currentChunkIndex = index
                try Task.checkCancellation()
                whisperKit.segmentDiscoveryCallback = { segments in
                    guard
                        let partialText = partialTextAccumulator.appendPresentableWindowText(
                            from: chunk.adjustedSegments(segments).map(\.text)
                        )
                    else {
                        return
                    }

                    let fraction = normalizedOverallProgress()
                    progressHandler?(
                        .make(
                            phase: .transcribing,
                            fraction: fraction > 0 ? fraction : 0,
                            modelDisplayName: job.modelDisplayName,
                            partialText: partialText,
                            isPartialTextSanitized: true
                        )
                    )
                }
                guard let currentPrefetch = prefetchTask else {
                    throw CancellationError()
                }
                let samples = try await currentPrefetch.value
                prefetchTask = nil
                if index + 1 < chunks.count {
                    startPrefetch(index: index + 1)
                }
                let chunkDecodeOptions = decodingOptionsByReusingDetectedLanguage(
                    decodeOptions,
                    detectedLanguage: detectedLanguage
                )
                let results = try await whisperKit.transcribe(
                    audioArray: samples,
                    decodeOptions: chunkDecodeOptions,
                    callback: { progress in
                        let overall = totalSeconds > 0 ? normalizedOverallProgress() : 0
                        progressHandler?(
                            .make(
                                phase: .transcribing,
                                fraction: overall,
                                modelDisplayName: job.modelDisplayName
                            )
                        )
                        // キャンセル時は false を返し、WhisperKit の内部処理を即時停止させる。
                        return !Task.isCancelled
                    }
                )
                if detectedLanguage == nil,
                    let language = results.first(where: { Self.containsRecognizedSpeech($0) })?.language,
                    !language.isEmpty
                {
                    detectedLanguage = language
                }
                let offsetResults = results.map { chunk.adjustedResult($0) }
                allResults.append(contentsOf: offsetResults)
            }

            try Task.checkCancellation()

            let merged = TranscriptionUtilities.mergeTranscriptionResults(allResults)
            progressHandler?(
                .make(phase: .finished, fraction: 1.0, modelDisplayName: job.modelDisplayName)
            )

            // RTF をログ・診断情報として記録する。
            let elapsed = Date().timeIntervalSince(measurementStart)
            if let duration = audioDuration, duration > 0 {
                let rtf = elapsed / duration
                AppLogger.info(
                    "Transcription RTF: \(String(format: "%.3f", rtf)) (elapsed \(String(format: "%.1f", elapsed))s / audio \(String(format: "%.1f", duration))s)",
                    logger: AppLogger.transcription
                )
            } else {
                AppLogger.info(
                    "Transcription elapsed: \(String(format: "%.1f", elapsed))s (audio duration unknown)",
                    logger: AppLogger.transcription
                )
            }

            let sourceFileFingerprint = await fingerprintValue
            return mapToTranscript(
                merged,
                sourceFileName: job.sourceFileName,
                tokenizer: whisperKit.tokenizer,
                modelID: job.modelID,
                sourceFileFingerprint: sourceFileFingerprint
            )
        } catch is CancellationError {
            throw AppError.transcriptionCancelled
        } catch let error as AppError {
            throw error
        } catch {
            throw AppError.transcriptionFailedWithReason(error)
        }
    }

}
