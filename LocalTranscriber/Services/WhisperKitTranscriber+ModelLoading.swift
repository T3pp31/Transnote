import AVFoundation
import CoreML
import Foundation
import WhisperKit

extension WhisperKitTranscriber {
    func prepareWhisperKit(
        modelName: String,
        modelDisplayName: String?,
        progressHandler: (@Sendable (TranscriptionProgressUpdate) -> Void)?
    ) async throws -> WhisperKit {
        requestedModelName = modelName
        if let whisperKit, currentModelName == modelName {
            return whisperKit
        }
        if let inFlight = modelPreparationTasks[modelName] {
            return try await withTaskCancellationHandler {
                try await inFlight.value
            } onCancel: {
                inFlight.cancel()
            }
        }

        let preparationTask = Task<WhisperKit, Error> {
            try await self.prepareWhisperKitExclusive(
                modelName: modelName,
                modelDisplayName: modelDisplayName,
                progressHandler: progressHandler
            )
        }
        modelPreparationTasks[modelName] = preparationTask
        defer { modelPreparationTasks[modelName] = nil }
        return try await withTaskCancellationHandler {
            try await preparationTask.value
        } onCancel: {
            preparationTask.cancel()
        }
    }

    private func prepareWhisperKitExclusive(
        modelName: String,
        modelDisplayName: String?,
        progressHandler: (@Sendable (TranscriptionProgressUpdate) -> Void)?
    ) async throws -> WhisperKit {
        AppDirectories.ensureDirectoriesExist()

        let modelPath = try resolveModelPath(
            modelName: modelName,
            modelDisplayName: modelDisplayName
        )

        guard modelAvailability.validateModelFolder(modelPath) else {
            throw AppError.transcriptionFailed(
                NSLocalizedString(
                    "モデルファイルが不正です。ツールバーの「モデルをダウンロード」ボタンから再ダウンロードしてください。",
                    comment: "Invalid model files guidance"
                )
            )
        }

        do {
            try await modelDownloadService.validateModelIntegrity(
                whisperKitModelName: modelName,
                downloadedFolder: modelPath
            )
        } catch {
            if error is CancellationError || Task.isCancelled {
                throw CancellationError()
            }
            AppLogger.error(
                "Cached model integrity validation failed for \(modelName): \(error)",
                logger: AppLogger.transcription
            )
            throw AppError.transcriptionFailed(
                NSLocalizedString(
                    "モデルファイルの整合性検証に失敗しました。ツールバーの「モデルをダウンロード」ボタンから再ダウンロードしてください。",
                    comment: "Cached model failed integrity validation"
                )
            )
        }

        progressHandler?(
            .make(phase: .loadingModel, fraction: 0, modelDisplayName: modelDisplayName)
        )

        do {
            let instance = try await loadWhisperKit(modelName: modelName, modelPath: modelPath)
            // 古い選択の事前ロードが新しい選択より後に完了しても、キャッシュを巻き戻さない。
            if requestedModelName == modelName {
                self.whisperKit = instance
                self.currentModelName = modelName
            }
            return instance
        } catch {
            AppLogger.error(
                "Model load failed at \(modelPath.lastPathComponent): \(error.localizedDescription)",
                logger: AppLogger.transcription
            )
            throw AppError.transcriptionFailed(
                NSLocalizedString(
                    "モデルの読み込みに失敗しました。ツールバーの「モデルをダウンロード」ボタンから再ダウンロードしてください。",
                    comment: "Model load failed guidance"
                )
            )
        }
    }

    func resolveModelPath(
        modelName: String,
        modelDisplayName: String?
    ) throws -> URL {
        if let existingPath = modelAvailability.modelFolder(for: modelName) {
            AppLogger.info("Using cached model at \(existingPath.lastPathComponent)", logger: AppLogger.transcription)
            return existingPath
        }

        let displayName = modelDisplayName ?? modelName
        throw AppError.modelNotDownloaded(displayName)
    }

    func loadWhisperKit(modelName: String, modelPath: URL) async throws -> WhisperKit {
        let config = WhisperKitConfig(
            model: modelName,
            downloadBase: AppDirectories.modelsDirectory,
            modelFolder: modelPath.path,
            computeOptions: Self.modelComputeOptions(
                mel: appConfig.computeMelUnitName,
                audioEncoder: appConfig.computeAudioEncoderUnitName,
                textDecoder: appConfig.computeTextDecoderUnitName,
                prefill: appConfig.computePrefillUnitName
            ),
            verbose: false,
            logLevel: .error,
            prewarm: true,
            load: true,
            download: false
        )

        return try await WhisperKit(config)
    }

    static func modelComputeOptions(
        mel: String,
        audioEncoder: String,
        textDecoder: String,
        prefill: String
    ) -> ModelComputeOptions {
        ModelComputeOptions(
            melCompute: computeUnits(named: mel) ?? .cpuAndGPU,
            audioEncoderCompute: computeUnits(named: audioEncoder) ?? .cpuAndNeuralEngine,
            textDecoderCompute: computeUnits(named: textDecoder) ?? .cpuAndNeuralEngine,
            prefillCompute: computeUnits(named: prefill) ?? .cpuOnly
        )
    }

    private static func computeUnits(named name: String) -> MLComputeUnits? {
        switch name {
        case "cpuOnly": return .cpuOnly
        case "cpuAndGPU": return .cpuAndGPU
        case "cpuAndNeuralEngine": return .cpuAndNeuralEngine
        case "all": return .all
        default: return nil
        }
    }

    /// WhisperKit が言語コードを明示指定できる言語（ISO 639-1）。
    /// ここに含まれない ID は自動検出（detectLanguage）にフォールバックする。

}
