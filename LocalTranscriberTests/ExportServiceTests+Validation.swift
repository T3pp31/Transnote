import XCTest

@testable import LocalTranscriber

extension ExportServiceTests {
    func testExportWithEmptySegmentsUsesFullText() throws {
        let transcript = Transcript(
            sourceFileName: "empty-segments.wav",
            fullText: "Only full text",
            segments: []
        )
        let srt = try exportService.content(for: transcript, format: .srt)
        let vtt = try exportService.content(for: transcript, format: .vtt)
        XCTAssertTrue(srt.contains("Only full text"))
        XCTAssertTrue(vtt.contains("Only full text"))
    }

    func testTimestampPrecision() throws {
        let transcript = Transcript(
            sourceFileName: "precision.wav",
            fullText: "tick",
            segments: [
                TranscriptSegment(startTime: 1.234, endTime: 5.678, text: "tick")
            ]
        )
        let srt = try exportService.content(for: transcript, format: .srt)
        XCTAssertTrue(srt.contains("00:00:01,234 --> 00:00:05,678"))
    }

    func testExportWithEmptySegmentsUsesMinimalDuration() throws {
        let transcript = Transcript(
            sourceFileName: "empty-segments.wav",
            fullText: "Only full text",
            segments: []
        )
        let srt = try exportService.content(for: transcript, format: .srt)
        let vtt = try exportService.content(for: transcript, format: .vtt)
        XCTAssertFalse(srt.contains("00:00:00,000 --> 00:00:00,000"))
        XCTAssertFalse(vtt.contains("00:00:00.000 --> 00:00:00.000"))
        XCTAssertTrue(srt.contains("00:00:00,000 --> 00:00:01,000"))
        XCTAssertTrue(vtt.contains("00:00:00.000 --> 00:00:01.000"))
    }

    func testClearedFullTextExportsNoEmptyCuesOrSegmentLines() throws {
        var transcript = Transcript(
            sourceFileName: "cleared.wav",
            fullText: "first\nsecond\nthird",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 1, text: "first"),
                TranscriptSegment(startTime: 1, endTime: 2, text: "second"),
                TranscriptSegment(startTime: 2, endTime: 3, text: "third"),
            ]
        )
        transcript.applyFullTextEdit("")

        // 再入力時の時刻配分に使うため、セグメントと時刻情報は保持する。
        XCTAssertEqual(transcript.segments.map(\.text), ["", "", ""])
        XCTAssertEqual(transcript.segments.map(\.startTime), [0, 1, 2])
        XCTAssertEqual(transcript.segments.map(\.endTime), [1, 2, 3])
        XCTAssertEqual(try exportService.content(for: transcript, format: .txt), "")
        XCTAssertEqual(try exportService.content(for: transcript, format: .srt), "")
        XCTAssertEqual(try exportService.content(for: transcript, format: .vtt), "WEBVTT")
        XCTAssertEqual(
            try exportService.content(for: transcript, format: .markdown),
            ["# Transcript: cleared.wav", "", "## Full Text", "", "", "", "## Segments", ""].joined(separator: "\n")
        )
    }

    func testSubtitleAndMarkdownExportsSkipBlankSegmentsAndRenumberCues() throws {
        let transcript = Transcript(
            sourceFileName: "gaps.wav",
            fullText: "a\n\n \t\nb",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 1, text: "a"),
                TranscriptSegment(startTime: 1, endTime: 2, text: ""),
                TranscriptSegment(startTime: 2, endTime: 3, text: " \t"),
                TranscriptSegment(startTime: 3, endTime: 4, text: "\n"),
                TranscriptSegment(startTime: 4, endTime: 5, text: "\u{0085}"),
                TranscriptSegment(startTime: 5, endTime: 6, text: "b"),
            ]
        )

        XCTAssertEqual(
            try exportService.content(for: transcript, format: .srt),
            "1\n00:00:00,000 --> 00:00:01,000\na\n\n2\n00:00:05,000 --> 00:00:06,000\nb"
        )
        XCTAssertEqual(
            try exportService.content(for: transcript, format: .vtt),
            "WEBVTT\n\n00:00:00.000 --> 00:00:01.000\na\n\n00:00:05.000 --> 00:00:06.000\nb"
        )
        let markdown = try exportService.content(for: transcript, format: .markdown)
        let segmentLines = try XCTUnwrap(markdown.components(separatedBy: "## Segments\n\n").last)
        XCTAssertEqual(segmentLines, "- [00:00:00.000 --> 00:00:01.000] a\n- [00:00:05.000 --> 00:00:06.000] b")
    }

    func testBlankFallbackSegmentIsNotExportedAsEmptyCue() throws {
        for fullText in ["", " \n\t"] {
            let transcript = Transcript(sourceFileName: "blank.wav", fullText: fullText, segments: [])

            XCTAssertEqual(try exportService.content(for: transcript, format: .srt), "", fullText.debugDescription)
            XCTAssertEqual(
                try exportService.content(for: transcript, format: .vtt), "WEBVTT", fullText.debugDescription)
        }
    }

    func testExportRejectsSegmentWithStartAfterEnd() throws {
        let transcript = Transcript(
            sourceFileName: "bad.wav",
            fullText: "bad",
            segments: [TranscriptSegment(startTime: 5, endTime: 2, text: "bad")]
        )
        XCTAssertThrowsError(try exportService.content(for: transcript, format: .srt))
    }

    func testExportRejectsOverlappingSegments() throws {
        let transcript = Transcript(
            sourceFileName: "overlap.wav",
            fullText: "overlap",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 3, text: "a"),
                TranscriptSegment(startTime: 2, endTime: 4, text: "b"),
            ]
        )
        XCTAssertThrowsError(try exportService.content(for: transcript, format: .srt))
    }

    func testExportRejectsNegativeStartTime() throws {
        let transcript = Transcript(
            sourceFileName: "negative.wav",
            fullText: "negative",
            segments: [TranscriptSegment(startTime: -1, endTime: 2, text: "bad")]
        )
        XCTAssertThrowsError(try exportService.content(for: transcript, format: .vtt))
    }

    func testExportRejectsHugeFiniteTimestamp() throws {
        let transcript = Transcript(
            sourceFileName: "huge.wav",
            fullText: "huge",
            segments: [
                TranscriptSegment(startTime: 0, endTime: Double(Int.max), text: "huge")
            ]
        )

        XCTAssertThrowsError(try exportService.content(for: transcript, format: .srt))
    }

    func testSRTAndVTTPreventBlankLineAndTimestampCueInjection() throws {
        let payloads = [
            "正規テキスト\n\n2\n00:00:05,000 --> 00:00:09,000\n偽装キュー",
            "正規テキスト\r\n\r\n00:00:05.000 --> 00:00:09.000\r\n偽装キュー",
            "正規テキスト\r\r   \r00:00:05.000 --> 00:00:09.000\r偽装キュー",
            "正規テキスト\n   \t  \nNOTE injected comment\n\n00:00:05.000 --> 00:00:09.000",
        ]

        for payload in payloads {
            let transcript = Transcript(
                sourceFileName: "cue.wav",
                fullText: payload,
                segments: [TranscriptSegment(startTime: 0, endTime: 2, text: payload)]
            )

            let srt = try exportService.content(for: transcript, format: .srt)
            let srtBlocks = srt.components(separatedBy: "\n\n")
            XCTAssertEqual(srtBlocks.count, 1, "SRT は 1 セグメント 1 キューを保証すること: \(payload.debugDescription)")
            let srtTextLines = srtBlocks[0].components(separatedBy: "\n").dropFirst(2)
            for line in srtTextLines {
                XCTAssertFalse(line.contains("-->"), "SRT 本文行に --> を含めてはならない: \(line)")
                XCTAssertFalse(line.trimmingCharacters(in: .whitespaces).isEmpty)
            }

            let vtt = try exportService.content(for: transcript, format: .vtt)
            let vttBlocks = vtt.components(separatedBy: "\n\n")
            XCTAssertEqual(vttBlocks.count, 2, "VTT は WEBVTT ヘッダ + 1 キューのみであること: \(payload.debugDescription)")
            XCTAssertEqual(vttBlocks[0], "WEBVTT")
            let vttTextLines = vttBlocks[1].components(separatedBy: "\n").dropFirst(1)
            for line in vttTextLines {
                XCTAssertFalse(line.contains("-->"), "VTT 本文行に --> を含めてはならない: \(line)")
                XCTAssertFalse(line.trimmingCharacters(in: .whitespaces).isEmpty)
            }
        }
    }
}
