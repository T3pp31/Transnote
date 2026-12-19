import Foundation

struct TranscriptionJob: Identifiable, Sendable {
    let id: UUID
    let audioFileURL: URL
    let sourceFileName: String
    let modelID: String
    let whisperKitModelName: String
    let modelDisplayName: String
    let languageID: String
    let vadEnabled: Bool
    /// 長時間音声を分割するチャンク長（秒）。デフォルト 600 秒（10分）。
    let chunkDuration: TimeInterval
    let concurrentWorkerCount: Int
    let temperatureFallbackCount: Int

    init(
        id: UUID = UUID(),
        audioFileURL: URL,
        sourceFileName: String,
        modelID: String,
        whisperKitModelName: String,
        modelDisplayName: String,
        languageID: String,
        vadEnabled: Bool = true,
        chunkDuration: TimeInterval = 600,
        concurrentWorkerCount: Int = 4,
        temperatureFallbackCount: Int = 1
    ) {
        self.id = id
        self.audioFileURL = audioFileURL
        self.sourceFileName = sourceFileName
        self.modelID = modelID
        self.whisperKitModelName = whisperKitModelName
        self.modelDisplayName = modelDisplayName
        self.languageID = languageID
        self.vadEnabled = vadEnabled
        self.chunkDuration = chunkDuration
        self.concurrentWorkerCount = concurrentWorkerCount
        self.temperatureFallbackCount = temperatureFallbackCount
    }
}
