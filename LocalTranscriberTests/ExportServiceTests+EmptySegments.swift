import XCTest

@testable import LocalTranscriber

extension ExportServiceTests {
    func testSubtitleAndMarkdownExportsSkipEmptySegments() throws {
        let transcript = Transcript(
            sourceFileName: "empty-segments.wav",
            fullText: "",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 1, text: ""),
                TranscriptSegment(startTime: 1, endTime: 2, text: "本文"),
            ]
        )

        let srt = try exportService.content(for: transcript, format: .srt)
        XCTAssertEqual(srt, "1\n00:00:01,000 --> 00:00:02,000\n本文")
        let vtt = try exportService.content(for: transcript, format: .vtt)
        XCTAssertFalse(vtt.contains("00:00:00.000 --> 00:00:01.000"))
        XCTAssertTrue(vtt.contains("00:00:01.000 --> 00:00:02.000\n本文"))
        let markdown = try exportService.content(for: transcript, format: .markdown)
        XCTAssertFalse(markdown.contains("[00:00:00.000 --> 00:00:01.000]"))
        XCTAssertTrue(markdown.contains("[00:00:01.000 --> 00:00:02.000] 本文"))

        var allEmpty = transcript
        allEmpty.segments[1].text = "  \n  "
        XCTAssertEqual(try exportService.content(for: allEmpty, format: .srt), "")
        XCTAssertEqual(try exportService.content(for: allEmpty, format: .vtt), "WEBVTT")
    }

}
