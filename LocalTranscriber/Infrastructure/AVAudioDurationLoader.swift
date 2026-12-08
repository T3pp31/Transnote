import AVFoundation
import Foundation

/// AVFoundation を使って音声ファイルの長さを取得するアダプタ。
struct AVAudioDurationLoader: AudioDurationLoading {
    init() {}

    func duration(of url: URL) async throws -> TimeInterval {
        try await AVURLAsset(url: url).load(.duration).seconds
    }
}
