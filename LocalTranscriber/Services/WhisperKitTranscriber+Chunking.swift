import AVFoundation
import Foundation
import WhisperKit

extension WhisperKitTranscriber {
    struct AudioPCMChunk: Sendable {
        let startSeconds: TimeInterval
        let endSeconds: TimeInterval
        /// 直前のチャンクと重なる先頭区間の実長（末尾の短いチャンクでは短くなる）。
        let overlapSeconds: TimeInterval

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

    nonisolated static func normalizedChunkProgress<Chunk>(
        chunks: [Chunk],
        currentChunkIndex: Int,
        chunkFraction: Double
    ) -> Double {
        min(1.0, (Double(currentChunkIndex) + max(0, chunkFraction)) / Double(max(1, chunks.count)))
    }

    nonisolated static func chunkStride(chunkDuration: TimeInterval) -> TimeInterval {
        let overlap = min(1.0, max(0.0, chunkDuration / 4))
        return max(min(0.1, chunkDuration), chunkDuration - overlap)
    }

    /// 長時間音声の PCM デコード範囲を計画する。実際の音声データは推論直前に
    /// `AudioProcessor.loadAudioAsFloatArray` からメモリへ読み、一時 M4A を作らない。
    nonisolated func planAudioPCMChunks(
        url: URL,
        chunkDuration: TimeInterval
    ) async throws -> [AudioPCMChunk] {
        try Task.checkCancellation()
        let asset = AVURLAsset(url: url)
        guard chunkDuration >= 0.1,
            let duration = try? await asset.load(.duration).seconds,
            duration > chunkDuration
        else {
            let duration = (try? await asset.load(.duration).seconds) ?? 0
            return [AudioPCMChunk(startSeconds: 0, endSeconds: duration, overlapSeconds: 0)]
        }

        let stride = Self.chunkStride(chunkDuration: chunkDuration)
        var chunks: [AudioPCMChunk] = []
        var start: TimeInterval = 0
        var previousEnd: TimeInterval = 0
        while start < duration {
            try Task.checkCancellation()
            let end = min(start + chunkDuration, duration)
            chunks.append(
                AudioPCMChunk(
                    startSeconds: start,
                    endSeconds: end,
                    overlapSeconds: max(0, min(previousEnd, end) - start)
                )
            )
            if end >= duration { break }
            previousEnd = end
            start += stride
        }
        return chunks.isEmpty ? [AudioPCMChunk(startSeconds: 0, endSeconds: duration, overlapSeconds: 0)] : chunks
    }

    /// 16kHz モノラル PCM を必要な範囲だけメモリへデコードする。
    /// WhisperKit へファイルパスを渡さないため、WhisperKit 側の再デコードと一時 AAC 書き出しを両方省く。
    nonisolated static func loadPCMSamples(
        url: URL,
        chunk: AudioPCMChunk
    ) async throws -> [Float] {
        try Task.checkCancellation()
        let samples = try AudioProcessor.loadAudioAsFloatArray(
            fromPath: url.path,
            startTime: chunk.startSeconds,
            endTime: chunk.endSeconds > chunk.startSeconds ? chunk.endSeconds : nil
        )
        try Task.checkCancellation()
        return samples
    }
}
