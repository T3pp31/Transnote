import AVFoundation
import Foundation
import WhisperKit

actor WhisperKitTranscriber: Transcriber {
    var activeTasks: [UUID: Task<Transcript, Error>] = [:]
    var whisperKit: WhisperKit?
    var currentModelName: String?
    let modelAvailability: ModelAvailabilityService
    let modelDownloadService: ModelDownloadService

    init(
        modelAvailability: ModelAvailabilityService = ModelAvailabilityService(),
        modelDownloadService: ModelDownloadService? = nil
    ) {
        self.modelAvailability = modelAvailability
        self.modelDownloadService =
            modelDownloadService
            ?? ModelDownloadService(modelAvailability: modelAvailability, sleepClock: ContinuousSleepClock())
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

            let whisperKit = try await prepareWhisperKit(
                modelName: job.whisperKitModelName,
                modelDisplayName: job.modelDisplayName,
                progressHandler: progressHandler
            )

            try Task.checkCancellation()

            guard FileManager.default.isReadableFile(atPath: job.audioFileURL.path) else {
                throw AppError.fileAccessDenied
            }

            let decodeOptions = makeDecodingOptions(languageID: job.languageID, vadEnabled: job.vadEnabled)

            progressHandler?(
                .make(phase: .convertingAudio, fraction: 0, modelDisplayName: job.modelDisplayName)
            )

            // 長時間音声はチャンク単位で処理する（WhisperKit への一度の投入を避ける）。
            let chunks = try await splitAudioIntoChunks(url: job.audioFileURL, chunkDuration: job.chunkDuration)
            defer {
                for chunk in chunks where chunk.url != job.audioFileURL {
                    try? FileManager.default.removeItem(at: chunk.url)
                }
            }

            // オーバーラップを含む実際のチャンク数で正規化し、両コールバックで同じスケールを使う。
            var currentChunkIndex = 0
            let normalizedOverallProgress: () -> Double = {
                Self.normalizedChunkProgress(
                    chunks: chunks,
                    currentChunkIndex: currentChunkIndex,
                    chunkFraction: whisperKit.progress.fractionCompleted
                )
            }

            var completedText: String = ""
            defer {
                whisperKit.segmentDiscoveryCallback = nil
            }

            var allResults: [TranscriptionResult] = []
            var processedSeconds: TimeInterval = 0
            var totalSeconds: TimeInterval =
                chunks.count > 1
                ? (try? await AVURLAsset(url: job.audioFileURL).load(.duration).seconds) ?? Double(chunks.count)
                : Double(chunks.count)

            for (index, chunk) in chunks.enumerated() {
                currentChunkIndex = index
                try Task.checkCancellation()
                whisperKit.segmentDiscoveryCallback = { segments in
                    guard
                        let partialText = TranscriptPartialTextBuilder.appendPresentableWindowText(
                            from: chunk.adjustedSegments(segments).map(\.text),
                            to: &completedText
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
                let results = try await whisperKit.transcribe(
                    audioPath: chunk.url.path,
                    decodeOptions: decodeOptions,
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
                let offsetResults = results.map { chunk.adjustedResult($0) }
                allResults.append(contentsOf: offsetResults)
                processedSeconds += (try? await AVURLAsset(url: chunk.url).load(.duration).seconds) ?? 0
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

            return mapToTranscript(
                merged,
                sourceFileName: job.sourceFileName,
                tokenizer: whisperKit.tokenizer,
                modelID: job.modelID,
                sourceFileFingerprint: AudioFileService.sha256(of: job.audioFileURL)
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
