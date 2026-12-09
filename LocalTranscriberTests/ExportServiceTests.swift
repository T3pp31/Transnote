import XCTest

@testable import LocalTranscriber

final class ExportServiceTests: XCTestCase {
    let exportService = ExportService()

    var sampleTranscript: Transcript {
        Transcript(
            sourceFileName: "meeting.wav",
            language: "ja",
            fullText: "こんにちは世界",
            segments: [
                TranscriptSegment(startTime: 0.0, endTime: 1.5, text: "こんにちは"),
                TranscriptSegment(startTime: 1.5, endTime: 3.0, text: "世界"),
            ]
        )
    }

    // MARK: - schemaVersion (#199)

    // MARK: - markdown escape (#200)

    // MARK: - Markdown HTML escape (#788)

    // MARK: - SRT/VTT cue injection hardening (#842)
}
