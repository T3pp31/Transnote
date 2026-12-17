import AVFoundation
import WhisperKit
import XCTest

@testable import LocalTranscriber

extension WhisperKitTranscriberTests {

    func testChunkStrideNeverExceedsChunkDuration() {
        XCTAssertEqual(WhisperKitTranscriber.chunkStride(chunkDuration: 0.05), 0.05, accuracy: 0.000001)
        XCTAssertEqual(WhisperKitTranscriber.chunkStride(chunkDuration: 0.4), 0.3, accuracy: 0.000001)
        for chunkDuration in [0.01, 0.05, 0.1, 0.4, 1.0, 10.0] {
            XCTAssertLessThanOrEqual(
                WhisperKitTranscriber.chunkStride(chunkDuration: chunkDuration), chunkDuration
            )
        }
    }

    func testNormalizedPCMChunkProgressUsesActualChunkCount() {
        let chunks = [
            WhisperKitTranscriber.AudioPCMChunk(startSeconds: 0, endSeconds: 0.4, overlapSeconds: 0),
            WhisperKitTranscriber.AudioPCMChunk(startSeconds: 0.3, endSeconds: 0.7, overlapSeconds: 0.1),
            WhisperKitTranscriber.AudioPCMChunk(startSeconds: 0.6, endSeconds: 1, overlapSeconds: 0.1),
        ]
        var previousFraction = 0.0
        for index in chunks.indices {
            for chunkFraction in [0.0, 0.5, 1.0] {
                let fraction = WhisperKitTranscriber.normalizedChunkProgress(
                    chunks: chunks,
                    currentChunkIndex: index,
                    chunkFraction: chunkFraction
                )
                XCTAssertGreaterThanOrEqual(fraction, previousFraction)
                previousFraction = fraction
            }
        }
        XCTAssertEqual(previousFraction, 1)
    }

    func makeAudioFile(name: String) throws -> URL {
        let url = temporaryRoot.appendingPathComponent(name)
        let format = try XCTUnwrap(AVAudioFormat(standardFormatWithSampleRate: 44100, channels: 1))
        let buffer = try XCTUnwrap(AVAudioPCMBuffer(pcmFormat: format, frameCapacity: 44100))
        buffer.frameLength = buffer.frameCapacity
        let samples = try XCTUnwrap(buffer.floatChannelData?[0])
        samples.initialize(repeating: 0, count: Int(buffer.frameLength))
        let settings: [String: Any] =
            name.hasSuffix(".wav")
            ? format.settings
            : [
                AVFormatIDKey: kAudioFormatMPEG4AAC,
                AVSampleRateKey: 44100,
                AVNumberOfChannelsKey: 1,
            ]
        let file = try AVAudioFile(forWriting: url, settings: settings)
        try file.write(from: buffer)
        return url
    }

    func testPCMChunkPlanUsesMemoryRangesWithoutWritingM4AFiles() async throws {
        let source = try makeAudioFile(name: "pcm-plan.wav")
        let before = try FileManager.default.contentsOfDirectory(atPath: temporaryRoot.path)

        let chunks = try await transcriber.planAudioPCMChunks(url: source, chunkDuration: 0.4)

        XCTAssertEqual(chunks.count, 3)
        for (actual, expected) in zip(chunks.map(\.startSeconds), [0.0, 0.3, 0.6]) {
            XCTAssertEqual(actual, expected, accuracy: 0.001)
        }
        for (actual, expected) in zip(chunks.map(\.endSeconds), [0.4, 0.7, 1.0]) {
            XCTAssertEqual(actual, expected, accuracy: 0.001)
        }
        for (actual, expected) in zip(chunks.map(\.overlapSeconds), [0.0, 0.1, 0.1]) {
            XCTAssertEqual(actual, expected, accuracy: 0.001)
        }
        let after = try FileManager.default.contentsOfDirectory(atPath: temporaryRoot.path)
        XCTAssertEqual(Set(after), Set(before))
        XCTAssertFalse(after.contains { $0.hasPrefix("chunk-") && $0.hasSuffix(".m4a") })
    }

    func testPCMChunkPlanDoesNotCreateFullyOverlappedTail() async throws {
        let source = try makeAudioFile(name: "pcm-tail.wav")
        let duration = try await AVURLAsset(url: source).load(.duration).seconds

        let chunks = try await transcriber.planAudioPCMChunks(url: source, chunkDuration: duration * 0.6)

        XCTAssertEqual(chunks.count, 2)
        let tail = try XCTUnwrap(chunks.last)
        XCTAssertEqual(tail.endSeconds, duration, accuracy: 0.001)
        XCTAssertLessThan(tail.overlapSeconds, tail.endSeconds - tail.startSeconds)
    }

    func testPCMChunkAdjustmentKeepsExistingBoundaryMergeSemantics() {
        let chunk = WhisperKitTranscriber.AudioPCMChunk(
            startSeconds: 599,
            endSeconds: 1200,
            overlapSeconds: 1
        )
        let result = TranscriptionResult(
            text: "重複 境界をまたぐ 次",
            segments: [
                TranscriptionSegment(
                    id: 0, seek: 0, start: 0.1, end: 0.9, text: "重複",
                    tokens: [], tokenLogProbs: [], temperature: 0, avgLogprob: 0,
                    compressionRatio: 0, noSpeechProb: 0
                ),
                TranscriptionSegment(
                    id: 1, seek: 0, start: 0.9, end: 1.4, text: "境界をまたぐ",
                    tokens: [], tokenLogProbs: [], temperature: 0, avgLogprob: 0,
                    compressionRatio: 0, noSpeechProb: 0
                ),
                TranscriptionSegment(
                    id: 2, seek: 0, start: 1.5, end: 2, text: "次",
                    tokens: [], tokenLogProbs: [], temperature: 0, avgLogprob: 0,
                    compressionRatio: 0, noSpeechProb: 0
                ),
            ],
            language: "ja",
            timings: TranscriptionTimings()
        )

        let adjusted = chunk.adjustedResult(result)

        XCTAssertEqual(adjusted.text, "境界をまたぐ 次")
        XCTAssertEqual(adjusted.segments.map(\.text), ["境界をまたぐ", "次"])
        XCTAssertEqual(adjusted.segments[0].start, 599.9, accuracy: 0.001)
        XCTAssertEqual(adjusted.segments[1].end, 601, accuracy: 0.001)
    }
}
