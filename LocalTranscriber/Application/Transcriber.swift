import Foundation

protocol Transcriber: Sendable {
    func transcribe(
        _ job: TranscriptionJob,
        progressHandler: (@Sendable (TranscriptionProgressUpdate) -> Void)?
    ) async throws -> Transcript

    func cancel(jobID: UUID) async

    /// バックグラウンドでモデルを事前ロードする。UI 非依存の最適化なので、
    /// テスト用 Transcriber では既定の no-op 実装を使えるようにする。
    func prewarmModel(modelName: String, modelDisplayName: String?) async
}

extension Transcriber {
    func prewarmModel(modelName _: String, modelDisplayName _: String?) async {}
}
