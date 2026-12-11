import AVFoundation
import Foundation
import WhisperKit

extension WhisperKitTranscriber {
    struct ChunkExportFailure: LocalizedError {
        let outputURL: URL
        let statusText: String

        var errorDescription: String? {
            "チャンクの書き出しに失敗しました: \(outputURL.lastPathComponent) (\(statusText))"
        }
    }

    struct AudioChunk: Sendable {
        let url: URL
        let startSeconds: TimeInterval
        /// 直前のチャンクと重なる先頭区間の実長（末尾の短いチャンクでは短くなる）。
        let overlapSeconds: TimeInterval

        init(url: URL, startSeconds: TimeInterval, overlapSeconds: TimeInterval = 0) {
            self.url = url
            self.startSeconds = startSeconds
            self.overlapSeconds = overlapSeconds
        }

        func adjustedSegments(_ segments: [TranscriptionSegment]) -> [TranscriptionSegment] {
            segments.compactMap { segment in
                // 重複区間に完全に含まれる発話は前のチャンクに任せる。
                // 区間をまたぐ発話は、未処理の内容を失わないよう残す。
                if overlapSeconds > 0 && segment.start >= 0 && segment.end <= Float(overlapSeconds) {
                    return nil
                }
                var adjusted = segment
                adjusted.start += Float(startSeconds)
                adjusted.end += Float(startSeconds)
                return adjusted
            }
        }

        func adjustedResult(_ result: TranscriptionResult) -> TranscriptionResult {
            // 入出力が同じ参照でも、更新前の件数を基準に除外を判定する。
            let originalSegmentCount = result.segments.count
            var adjusted = result
            adjusted.segments = adjustedSegments(result.segments)
            if adjusted.segments.count != originalSegmentCount {
                // セグメントだけでなく、マージに渡す全文からも除外する。
                adjusted.text = adjusted.segments.map(\.text).joined(separator: " ")
            }
            return adjusted
        }
    }

    nonisolated static func normalizedChunkProgress(
        chunks: [AudioChunk],
        currentChunkIndex: Int,
        chunkFraction: Double
    ) -> Double {
        min(1.0, (Double(currentChunkIndex) + max(0, chunkFraction)) / Double(max(1, chunks.count)))
    }

    nonisolated static func chunkStride(chunkDuration: TimeInterval) -> TimeInterval {
        let overlap = min(1.0, max(0.0, chunkDuration / 4))
        return max(min(0.1, chunkDuration), chunkDuration - overlap)
    }

    nonisolated func splitAudioIntoChunks(
        url: URL,
        chunkDuration: TimeInterval,
        outputDirectory: URL = AppDirectories.transientAudioDirectory,
        makeExportSession: (AVAsset) -> AVAssetExportSession? = {
            AVAssetExportSession(asset: $0, presetName: AVAssetExportPresetAppleM4A)
        }
    ) async throws -> [AudioChunk] {
        try Task.checkCancellation()
        guard chunkDuration > 0 else { return [AudioChunk(url: url, startSeconds: 0)] }
        let asset = AVURLAsset(url: url)
        guard let duration = try? await asset.load(.duration).seconds, duration > chunkDuration else {
            return [AudioChunk(url: url, startSeconds: 0)]
        }

        // チャンク境界をまたぐ発話を失わないよう、隣接チャンクにオーバーラップを持たせる。
        // stride がチャンク長を超えると未処理区間ができるため、短いチャンクでは上限を chunkDuration に揃える。
        let stride = Self.chunkStride(chunkDuration: chunkDuration)
        // 同時実行や前回の残留ファイルとの衝突を避ける。
        let exportID = UUID().uuidString
        var outputChunks: [AudioChunk] = []
        var createdURLs: [URL] = []
        var completed = false
        defer {
            if !completed {
                for outputURL in createdURLs {
                    try? FileManager.default.removeItem(at: outputURL)
                }
            }
        }
        try FileManager.default.createDirectory(at: outputDirectory, withIntermediateDirectories: true)
        var start: TimeInterval = 0
        var previousEnd: TimeInterval = 0
        var index = 0
        while start < duration {
            try Task.checkCancellation()
            let end = min(start + chunkDuration, duration)
            let outputURL = outputDirectory.appendingPathComponent("chunk-\(exportID)-\(index).m4a")
            createdURLs.append(outputURL)

            guard let export = makeExportSession(asset) else {
                throw ChunkExportFailure(outputURL: outputURL, statusText: "export session unavailable")
            }
            export.outputURL = outputURL
            export.outputFileType = .m4a
            export.timeRange = CMTimeRange(
                start: CMTime(seconds: start, preferredTimescale: 600),
                end: CMTime(seconds: end, preferredTimescale: 600))

            await withTaskCancellationHandler {
                await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                    export.exportAsynchronously { continuation.resume() }
                }
            } onCancel: {
                export.cancelExport()
            }
            try Task.checkCancellation()
            guard export.status == .completed else {
                let statusMessage = export.error?.localizedDescription ?? "unknown error"
                throw ChunkExportFailure(outputURL: outputURL, statusText: "\(export.status) \(statusMessage)")
            }
            outputChunks.append(
                AudioChunk(
                    url: outputURL,
                    startSeconds: start,
                    overlapSeconds: max(0, min(previousEnd, end) - start)
                ))
            previousEnd = end
            index += 1
            start += stride
        }
        completed = true
        return outputChunks.isEmpty ? [AudioChunk(url: url, startSeconds: 0)] : outputChunks
    }

}
