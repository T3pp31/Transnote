import AVFoundation
import XCTest

@testable import LocalTranscriber

extension WhisperKitTranscriberTests {
    func testSplitShortAudioReturnsOriginalFile() async throws {
        let source = try makeAudioFile(name: "short.m4a")
        let chunks = try await transcriber.splitAudioIntoChunks(url: source, chunkDuration: 10)
        XCTAssertEqual(chunks.map(\.url), [source])
        XCTAssertEqual(chunks.map(\.startSeconds), [0])
        XCTAssertEqual(chunks.map(\.overlapSeconds), [0])
        for (fraction, expected) in [(-0.5, 0.0), (0, 0), (0.5, 0.5), (1, 1), (1.5, 1)] {
            XCTAssertEqual(
                WhisperKitTranscriber.normalizedChunkProgress(
                    chunks: chunks, currentChunkIndex: 0, chunkFraction: fraction
                ),
                expected, accuracy: 0.000001
            )
        }
    }

    func testChunkStrideNeverExceedsChunkDuration() {
        XCTAssertEqual(WhisperKitTranscriber.chunkStride(chunkDuration: 0.05), 0.05, accuracy: 0.000001)
        XCTAssertEqual(WhisperKitTranscriber.chunkStride(chunkDuration: 0.4), 0.3, accuracy: 0.000001)
        for chunkDuration in [0.01, 0.05, 0.1, 0.4, 1.0, 10.0] {
            XCTAssertLessThanOrEqual(
                WhisperKitTranscriber.chunkStride(chunkDuration: chunkDuration), chunkDuration
            )
        }
    }

    func testSplitPCMWaveReencodesChunksToM4A() async throws {
        let source = try makeAudioFile(name: "long.wav")
        let sourceDuration = try await AVURLAsset(url: source).load(.duration).seconds
        let presetRecorder = ExportPresetRecorder()
        let chunks = try await transcriber.splitAudioIntoChunks(
            url: source,
            chunkDuration: 0.4,
            outputDirectory: temporaryRoot.appendingPathComponent("wav-chunks", isDirectory: true),
            makeExportSession: { asset, preset in
                presetRecorder.record(preset)
                return AVAssetExportSession(asset: asset, presetName: preset)
            }
        )

        XCTAssertGreaterThan(chunks.count, 1)
        XCTAssertEqual(presetRecorder.presets.first, AVAssetExportPresetAppleM4A)
        XCTAssertTrue(chunks.allSatisfy { $0.url.pathExtension == "m4a" })
        for chunk in chunks {
            XCTAssertTrue(FileManager.default.fileExists(atPath: chunk.url.path))
            let duration = try await AVURLAsset(url: chunk.url).load(.duration).seconds
            let expectedDuration = min(0.4, sourceDuration - chunk.startSeconds)
            XCTAssertEqual(duration, expectedDuration, accuracy: 0.08)
        }
    }

    func testCompressedInputUsesPassthroughPreset() async throws {
        let source = try makeAudioFile(name: "compressed.m4a")
        let presetRecorder = ExportPresetRecorder()
        let chunks = try await transcriber.splitAudioIntoChunks(
            url: source,
            chunkDuration: 0.4,
            outputDirectory: temporaryRoot.appendingPathComponent("compressed-chunks", isDirectory: true),
            makeExportSession: { asset, preset in
                presetRecorder.record(preset)
                return AVAssetExportSession(asset: asset, presetName: preset)
            }
        )

        XCTAssertGreaterThan(chunks.count, 1)
        XCTAssertEqual(presetRecorder.presets.first, AVAssetExportPresetPassthrough)
    }

    func testTooShortChunkDurationReturnsOriginalFileWithoutExport() async throws {
        let source = try makeAudioFile(name: "tiny-chunks.m4a")
        var sessionCount = 0

        let chunks = try await transcriber.splitAudioIntoChunks(
            url: source,
            chunkDuration: 0.05,
            outputDirectory: temporaryRoot.appendingPathComponent("tiny-chunks", isDirectory: true),
            makeExportSession: { asset, preset in
                sessionCount += 1
                return AVAssetExportSession(asset: asset, presetName: preset)
            }
        )

        XCTAssertEqual(chunks.map(\.url), [source])
        XCTAssertEqual(sessionCount, 0)
    }

    func testOverlappingChunkProgressDoesNotFinishBeforeLastChunk() async throws {
        let source = try makeAudioFile(name: "progress.m4a")
        let duration = try await AVURLAsset(url: source).load(.duration).seconds
        let chunks = try await transcriber.splitAudioIntoChunks(
            url: source, chunkDuration: duration / 2,
            outputDirectory: temporaryRoot.appendingPathComponent("chunks", isDirectory: true)
        )
        // チャンク長で割ると2個だが、オーバーラップを含む実際の分割結果は3個になる。
        XCTAssertEqual(chunks.count, 3)
        let expectedFractions = [
            [0.0, 1.0 / 6, 1.0 / 3],
            [1.0 / 3, 0.5, 2.0 / 3],
            [2.0 / 3, 5.0 / 6, 1.0],
        ]
        var previousFraction = 0.0
        for (index, expected) in expectedFractions.enumerated() {
            for (chunkFraction, expectedFraction) in zip([0.0, 0.5, 1.0], expected) {
                let fraction = WhisperKitTranscriber.normalizedChunkProgress(
                    chunks: chunks, currentChunkIndex: index, chunkFraction: chunkFraction
                )
                XCTAssertEqual(fraction, expectedFraction, accuracy: 0.000001)
                XCTAssertGreaterThanOrEqual(fraction, previousFraction)
                if index < chunks.count - 1 {
                    XCTAssertLessThan(fraction, 1)
                }
                previousFraction = fraction
            }
        }
        XCTAssertEqual(previousFraction, 1)
    }

    func testNonPositiveChunkDurationKeepsSingleChunkProgress() async throws {
        let source = try makeAudioFile(name: "unsplit.m4a")
        for chunkDuration in [0.0, -1.0] {
            let chunks = try await transcriber.splitAudioIntoChunks(url: source, chunkDuration: chunkDuration)
            XCTAssertEqual(chunks.map(\.url), [source])
            XCTAssertEqual(chunks.map(\.startSeconds), [0])
            for fraction in [0.0, 0.5, 1.0] {
                XCTAssertEqual(
                    WhisperKitTranscriber.normalizedChunkProgress(
                        chunks: chunks, currentChunkIndex: 0, chunkFraction: fraction
                    ),
                    fraction, accuracy: 0.000001
                )
            }
        }
    }

    func testSplitAudioPreservesOffsetsAndUsesUniqueFiles() async throws {
        let source = try makeAudioFile(name: "source.m4a")
        let output = temporaryRoot.appendingPathComponent("chunks", isDirectory: true)
        let first = try await transcriber.splitAudioIntoChunks(
            url: source, chunkDuration: 0.4, outputDirectory: output
        )
        let second = try await transcriber.splitAudioIntoChunks(
            url: source, chunkDuration: 0.4, outputDirectory: output
        )
        assertChunkOffsets(first)
        XCTAssertEqual(first.count, second.count)
        XCTAssertTrue(Set(first.map(\.url)).isDisjoint(with: second.map(\.url)))
        for chunk in first + second {
            XCTAssertNotEqual(chunk.url, source)
            XCTAssertTrue(FileManager.default.fileExists(atPath: chunk.url.path))
            let duration = try await AVURLAsset(url: chunk.url).load(.duration).seconds
            XCTAssertGreaterThan(duration, 0)
        }
    }

    func testSplitTracksActualOverlapForFullyCoveredTail() async throws {
        let source = try makeAudioFile(name: "tail.m4a")
        let duration = try await AVURLAsset(url: source).load(.duration).seconds
        let chunks = try await transcriber.splitAudioIntoChunks(
            url: source, chunkDuration: duration * 0.6,
            outputDirectory: temporaryRoot.appendingPathComponent("tail-chunks", isDirectory: true)
        )

        XCTAssertEqual(chunks.count, 3)
        let tail = try XCTUnwrap(chunks.last)
        XCTAssertEqual(tail.overlapSeconds, duration - tail.startSeconds, accuracy: 0.001)
        XCTAssertGreaterThan(tail.overlapSeconds, 0)
        XCTAssertLessThan(tail.overlapSeconds, duration * 0.15)
    }

    func testChunkOffsetAssertionReportsFailureForEmptyChunks() {
        XCTExpectFailure("Empty chunks must report an assertion failure without trapping") {
            assertChunkOffsets([])
        }
    }

    func testChunkOffsetAssertionReportsFailureForSingleChunk() {
        let chunk = WhisperKitTranscriber.AudioChunk(
            url: temporaryRoot.appendingPathComponent("source.m4a"), startSeconds: 0
        )
        XCTExpectFailure("A single chunk must report an assertion failure without trapping") {
            assertChunkOffsets([chunk])
        }
    }

    func assertChunkOffsets(
        _ chunks: [WhisperKitTranscriber.AudioChunk],
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        guard chunks.count > 1 else {
            return XCTFail("Expected multiple chunks, got \(chunks.count)", file: file, line: line)
        }
        XCTAssertEqual(chunks.first?.startSeconds, 0, file: file, line: line)
        XCTAssertEqual(chunks[1].startSeconds, 0.3, accuracy: 0.001, file: file, line: line)
        XCTAssertEqual(chunks[0].overlapSeconds, 0, file: file, line: line)
        XCTAssertEqual(chunks[1].overlapSeconds, 0.1, accuracy: 0.001, file: file, line: line)
    }

    func testMissingExportSessionThrowsWithoutLeavingPartialChunks() async throws {
        let source = try makeAudioFile(name: "source.m4a")
        let output = temporaryRoot.appendingPathComponent("chunks", isDirectory: true)
        var sessionCount = 0
        do {
            _ = try await transcriber.splitAudioIntoChunks(
                url: source, chunkDuration: 0.4, outputDirectory: output,
                makeExportSession: { asset, _ in
                    sessionCount += 1
                    guard sessionCount == 1 else { return nil }
                    return AVAssetExportSession(asset: asset, presetName: AVAssetExportPresetPassthrough)
                }
            )
            XCTFail("Expected session creation to fail on the second chunk")
        } catch let error as WhisperKitTranscriber.ChunkExportFailure {
            XCTAssertEqual(error.statusText, "export session unavailable")
        }
        XCTAssertEqual(sessionCount, 2)
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: output.path), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }

    func testCancelledSplitDoesNotCreateFiles() async throws {
        let source = try makeAudioFile(name: "source.m4a")
        let output = temporaryRoot.appendingPathComponent("chunks", isDirectory: true)
        let task = Task {
            withUnsafeCurrentTask { $0?.cancel() }
            return try await transcriber.splitAudioIntoChunks(
                url: source, chunkDuration: 0.4, outputDirectory: output
            )
        }
        do {
            _ = try await task.value
            XCTFail("Expected cancellation")
        } catch is CancellationError {
            XCTAssertFalse(FileManager.default.fileExists(atPath: output.path))
        }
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

    func testFailedExportThrowsAndDeletesPartialOutput() async throws {
        // A session with no media tracks must fail to export.
        let source = try makeAudioFile(name: "source.m4a")
        let output = temporaryRoot.appendingPathComponent("chunks", isDirectory: true)
        do {
            _ = try await transcriber.splitAudioIntoChunks(
                url: source, chunkDuration: 0.4, outputDirectory: output,
                makeExportSession: { _, _ in
                    AVAssetExportSession(asset: AVMutableComposition(), presetName: AVAssetExportPresetPassthrough)
                }
            )
            XCTFail("Expected an empty asset export to fail")
        } catch let error as WhisperKitTranscriber.ChunkExportFailure {
            XCTAssertFalse(error.statusText.isEmpty)
            XCTAssertTrue(error.outputURL.path.hasPrefix(output.path))
        }
        XCTAssertEqual(try FileManager.default.contentsOfDirectory(atPath: output.path), [])
        XCTAssertTrue(FileManager.default.fileExists(atPath: source.path))
    }
}

private final class ExportPresetRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recordedPresets: [String] = []

    var presets: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recordedPresets
    }

    func record(_ preset: String) {
        lock.lock()
        recordedPresets.append(preset)
        lock.unlock()
    }
}
