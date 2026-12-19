import AVFoundation
import WhisperKit
import XCTest

@testable import LocalTranscriber

final class WhisperKitTranscriberTests: XCTestCase {
    var temporaryRoot: URL!
    var transcriber: WhisperKitTranscriber!

    override func setUpWithError() throws {
        temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        let availability = ModelAvailabilityService(modelsRoot: temporaryRoot)
        transcriber = WhisperKitTranscriber(modelAvailability: availability)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryRoot)
        temporaryRoot = nil
        transcriber = nil
    }

    func testTranscribeFailsWhenModelNotDownloaded() async {
        let audioURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("missing-model-test.wav")
        FileManager.default.createFile(atPath: audioURL.path, contents: Data(), attributes: nil)
        defer { try? FileManager.default.removeItem(at: audioURL) }

        let job = TranscriptionJob(
            audioFileURL: audioURL,
            sourceFileName: audioURL.lastPathComponent,
            modelID: "base",
            whisperKitModelName: "base",
            modelDisplayName: "Base",
            languageID: "auto"
        )

        do {
            _ = try await transcriber.transcribe(job)
            XCTFail("Expected modelNotDownloaded error")
        } catch let error as AppError {
            guard case .modelNotDownloaded("Base") = error else {
                return XCTFail("Unexpected AppError: \(error)")
            }
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testTranscribeRejectsCachedModelWhenIntegrityValidationFails() async throws {
        let modelFolder = temporaryRoot.appendingPathComponent("openai_whisper-base", isDirectory: true)
        try FileManager.default.createDirectory(at: modelFolder, withIntermediateDirectories: true)
        for name in ["MelSpectrogram", "AudioEncoder", "TextDecoder"] {
            try Data("model".utf8).write(to: modelFolder.appendingPathComponent("\(name).mlmodelc"))
        }
        let audioURL = temporaryRoot.appendingPathComponent("integrity-test.wav")
        try Data().write(to: audioURL)

        let job = TranscriptionJob(
            audioFileURL: audioURL,
            sourceFileName: audioURL.lastPathComponent,
            modelID: "base",
            whisperKitModelName: "base",
            modelDisplayName: "Base",
            languageID: "auto"
        )

        do {
            _ = try await transcriber.transcribe(job)
            XCTFail("Expected cached model integrity failure")
        } catch AppError.transcriptionFailed(let message) {
            let expectedMessage = L(
                "モデルファイルの整合性検証に失敗しました。"
                    + "ツールバーの「モデルをダウンロード」ボタンから再ダウンロードしてください。"
            )
            XCTAssertEqual(message, expectedMessage)
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
        XCTAssertTrue(FileManager.default.fileExists(atPath: modelFolder.path))
    }

    func testChunkResultsRemoveOverlapFromBothTextAndSegmentsBeforeMerge() throws {
        let firstChunk = WhisperKitTranscriber.AudioPCMChunk(
            startSeconds: 0,
            endSeconds: 600,
            overlapSeconds: 0
        )
        let nextChunk = WhisperKitTranscriber.AudioPCMChunk(
            startSeconds: 599, endSeconds: 1199, overlapSeconds: 1
        )
        let first = makeResult(segments: [
            makeSegment(start: 0, end: 1, text: "はじめ"),
            makeSegment(start: 599.1, end: 599.3, text: "重複"),
            makeSegment(start: 599.4, end: 600, text: "境界内"),
        ])
        let overlapOnly = makeResult(segments: [
            makeSegment(start: 0.1, end: 0.3, text: "重複")
        ])
        let mixed = makeResult(segments: [
            makeSegment(start: 0.4, end: 1, text: "境界内"),
            makeSegment(start: 0.8, end: 1.5, text: "境界をまたぐ発話"),
            // 同じ文字列でも、重複区間外での実際の繰り返しは残す。
            makeSegment(start: 1.5, end: 2, text: "重複"),
        ])

        let adjustedFirst = firstChunk.adjustedResult(first)
        let adjustedOverlap = nextChunk.adjustedResult(overlapOnly)
        let adjustedMixed = nextChunk.adjustedResult(mixed)
        XCTAssertTrue(adjustedOverlap.segments.isEmpty)
        XCTAssertEqual(adjustedOverlap.text, "")
        XCTAssertEqual(adjustedMixed.text, "境界をまたぐ発話 重複")
        XCTAssertEqual(adjustedMixed.language, mixed.language)
        let crossing = try XCTUnwrap(adjustedMixed.segments.first)
        let repeated = try XCTUnwrap(adjustedMixed.segments.last)
        XCTAssertEqual(crossing.start, 599.8, accuracy: 0.001)
        XCTAssertEqual(crossing.end, 600.5, accuracy: 0.001)
        XCTAssertEqual(repeated.start, 600.5, accuracy: 0.001)
        XCTAssertEqual(repeated.end, 601, accuracy: 0.001)

        let merged = TranscriptionUtilities.mergeTranscriptionResults([
            adjustedFirst, adjustedOverlap, adjustedMixed,
        ])
        XCTAssertEqual(merged.segments.map(\.text), ["はじめ", "重複", "境界内", "境界をまたぐ発話", "重複"])
        XCTAssertEqual(merged.text.components(separatedBy: "重複").count - 1, 2)
        XCTAssertEqual(merged.text.components(separatedBy: "境界内").count - 1, 1)
    }

    func testChunkWithoutOverlapPreservesTextAndAllSegments() throws {
        let result = makeResult(
            segments: [
                makeSegment(start: 0, end: 0, text: "先頭"),
                makeSegment(start: 0.2, end: 1, text: "発話"),
            ], text: " 先頭  発話 ")

        for startSeconds in [0.0, 599.0] {
            let chunk = WhisperKitTranscriber.AudioPCMChunk(
                startSeconds: startSeconds,
                endSeconds: startSeconds + 600,
                overlapSeconds: 0
            )
            let adjusted = chunk.adjustedResult(result)
            XCTAssertEqual(adjusted.text, result.text)
            XCTAssertEqual(adjusted.segments.map(\.text), result.segments.map(\.text))
            let first = try XCTUnwrap(adjusted.segments.first)
            let last = try XCTUnwrap(adjusted.segments.last)
            XCTAssertEqual(first.start, Float(startSeconds), accuracy: 0.001)
            XCTAssertEqual(last.end, Float(startSeconds + 1), accuracy: 0.001)
        }
    }

    func testChunkWithOverlapButNoRemovedSegmentsPreservesText() {
        let chunk = WhisperKitTranscriber.AudioPCMChunk(
            startSeconds: 599, endSeconds: 1199, overlapSeconds: 1
        )
        let originalText = " 境界をまたぐ発話  次の発話 "
        let result = makeResult(
            segments: [
                makeSegment(start: 0.9, end: 1.5, text: "境界をまたぐ発話"),
                makeSegment(start: 1.5, end: 2, text: "次の発話"),
            ], text: originalText)

        let adjusted = chunk.adjustedResult(result)
        XCTAssertEqual(adjusted.text, originalText)
        XCTAssertEqual(adjusted.segments.map(\.text), ["境界をまたぐ発話", "次の発話"])
    }

    func testPartialTextFiltersOverlapAcrossDiscoveryWindows() {
        let firstChunk = WhisperKitTranscriber.AudioPCMChunk(
            startSeconds: 0,
            endSeconds: 600,
            overlapSeconds: 0
        )
        let nextChunk = WhisperKitTranscriber.AudioPCMChunk(
            startSeconds: 599, endSeconds: 1199, overlapSeconds: 1
        )
        var completedText = ""
        let firstText = TranscriptPartialTextBuilder.appendPresentableWindowText(
            from: firstChunk.adjustedSegments([
                makeSegment(start: 599.2, end: 600, text: "重複")
            ]).map(\.text),
            to: &completedText
        )
        XCTAssertEqual(firstText, "重複")

        let overlapText = TranscriptPartialTextBuilder.appendPresentableWindowText(
            from: nextChunk.adjustedSegments([
                makeSegment(start: 0.2, end: 1, text: "重複")
            ]).map(\.text),
            to: &completedText
        )
        XCTAssertNil(overlapText)
        XCTAssertEqual(completedText, "重複")

        let nextText = TranscriptPartialTextBuilder.appendPresentableWindowText(
            from: nextChunk.adjustedSegments([
                makeSegment(start: 0.9, end: 1.5, text: "境界をまたぐ発話"),
                makeSegment(start: 1.5, end: 2, text: "新しい発話"),
            ]).map(\.text),
            to: &completedText
        )
        XCTAssertEqual(nextText, "重複 境界をまたぐ発話 新しい発話")
        XCTAssertEqual(completedText, nextText)
    }

    func testShortTailUsesActualOverlapBoundary() throws {
        let tail = WhisperKitTranscriber.AudioPCMChunk(
            startSeconds: 0.9, endSeconds: 1.9, overlapSeconds: 0.05
        )
        let adjusted = tail.adjustedResult(
            makeResult(segments: [
                makeSegment(start: 0, end: 0.05, text: "重複"),
                makeSegment(start: 0.04, end: 0.06, text: "またぐ"),
            ]))
        XCTAssertEqual(adjusted.text, "またぐ")
        XCTAssertEqual(adjusted.segments.count, 1)
        let segment = try XCTUnwrap(adjusted.segments.first)
        XCTAssertEqual(segment.start, 0.94, accuracy: 0.001)
        XCTAssertEqual(segment.end, 0.96, accuracy: 0.001)
    }

    func testContainsRecognizedSpeechRejectsSilentEmptyResult() {
        let result = makeResult(segments: [], text: " \n ")

        XCTAssertFalse(WhisperKitTranscriber.containsRecognizedSpeech(result))
    }

    func testContainsRecognizedSpeechAcceptsPresentableSegmentText() {
        let result = makeResult(
            segments: [makeSegment(start: 0, end: 1, text: "発話")],
            text: ""
        )

        XCTAssertTrue(WhisperKitTranscriber.containsRecognizedSpeech(result))
    }

    private func makeSegment(start: Float, end: Float, text: String) -> TranscriptionSegment {
        TranscriptionSegment(
            id: 0, seek: 0, start: start, end: end, text: text,
            tokens: [], tokenLogProbs: [], temperature: 0, avgLogprob: 0,
            compressionRatio: 0, noSpeechProb: 0
        )
    }

    private func makeResult(segments: [TranscriptionSegment], text: String? = nil) -> TranscriptionResult {
        TranscriptionResult(
            text: text ?? segments.map(\.text).joined(separator: " "),
            segments: segments,
            language: "ja",
            timings: TranscriptionTimings()
        )
    }

}
