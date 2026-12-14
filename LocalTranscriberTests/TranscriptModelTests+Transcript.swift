import XCTest

@testable import LocalTranscriber

extension TranscriptModelTests {
    func testTranscriptCodableRoundTrip() throws {
        let original = Transcript(
            id: UUID(uuidString: "A1B2C3D4-E5F6-7890-ABCD-EF1234567890")!,
            sourceFileName: "sample.wav",
            language: "en",
            createdAt: Date(timeIntervalSince1970: 1_700_000_000),
            fullText: "Hello world",
            segments: [
                TranscriptSegment(
                    id: UUID(uuidString: "B2C3D4E5-F6A7-8901-BCDE-F12345678901")!,
                    startTime: 0.0,
                    endTime: 1.2,
                    text: "Hello"
                ),
                TranscriptSegment(
                    id: UUID(uuidString: "C3D4E5F6-A7B8-9012-CDEF-123456789012")!,
                    startTime: 1.2,
                    endTime: 2.4,
                    text: "world"
                ),
            ]
        )

        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(original)

        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(Transcript.self, from: data)

        XCTAssertEqual(decoded.id, original.id)
        XCTAssertEqual(decoded.sourceFileName, original.sourceFileName)
        XCTAssertEqual(decoded.language, original.language)
        XCTAssertEqual(decoded.fullText, original.fullText)
        guard decoded.segments.count == original.segments.count else {
            return XCTFail("segments count mismatch: \(decoded.segments.count)")
        }
        XCTAssertEqual(decoded.segments[0].text, "Hello")
        XCTAssertEqual(decoded.segments[1].endTime, 2.4)
    }

    func testTranscriptSegmentIdentifiable() throws {
        let first = TranscriptSegment(startTime: 0, endTime: 1, text: "first")
        let second = TranscriptSegment(startTime: 1, endTime: 2, text: "second")
        XCTAssertNotEqual(first.id, second.id)

        let data = try JSONEncoder().encode([first, second])
        let decoded = try JSONDecoder().decode([TranscriptSegment].self, from: data)
        XCTAssertEqual(decoded.map(\.id), [first.id, second.id])
    }

    func testTranscriptSegmentTimestampFormatting() {
        let segment = TranscriptSegment(startTime: 3_723.456, endTime: 3_724, text: "test")

        XCTAssertEqual(segment.formattedStartTime, "01:02:03.456")
        XCTAssertEqual(segment.accessibilityStartTimestamp, "1時間2分3秒")
    }

    func testTranscriptSegmentTimestampFormattingDoesNotTruncateLargeHours() {
        let hours = 2_147_483_648
        let segment = TranscriptSegment(
            startTime: TimeInterval(hours * 3_600), endTime: TimeInterval(hours * 3_600 + 1), text: "test")

        XCTAssertEqual(segment.formattedStartTime, "\(hours):00:00.000")
        XCTAssertEqual(segment.accessibilityStartTimestamp, "\(hours)時間0分0秒")
    }

    func testTranscriptSegmentTimestampFormattingClampsInvalidValues() {
        let invalidValues: [TimeInterval] = [
            .nan,
            .infinity,
            -.infinity,
            -1,
            Double(Int.max) / 1000 + 1,
        ]

        for value in invalidValues {
            let segment = TranscriptSegment(startTime: value, endTime: value + 1, text: "test")

            XCTAssertFalse(segment.formattedStartTime.isEmpty)
            XCTAssertFalse(segment.accessibilityStartTimestamp.isEmpty)
        }
    }

    func testTranscriptSegmentTimestampFormattingClampsNonFiniteValuesToZero() {
        let invalidValues: [TimeInterval] = [.nan, .infinity, -.infinity, -1]

        for value in invalidValues {
            let segment = TranscriptSegment(startTime: value, endTime: 1, text: "test")

            XCTAssertEqual(segment.formattedStartTime, "00:00:00.000")
            XCTAssertEqual(segment.accessibilityStartTimestamp, "0秒")
        }
    }

    func testExportFormatFileExtensions() {
        XCTAssertEqual(ExportFormat.markdown.fileExtension, "md")
        XCTAssertEqual(ExportFormat.srt.fileExtension, "srt")
        XCTAssertEqual(ExportFormat.vtt.fileExtension, "vtt")
    }

    func testTranscriptRejectsUnsupportedSchemaVersion() throws {
        let json = """
            {
              "id": "\(UUID().uuidString)",
              "sourceFileName": "sample.wav",
              "createdAt": "2026-01-01T00:00:00Z",
              "fullText": "hello",
              "segments": [],
              "schemaVersion": 999
            }
            """
        let data = try XCTUnwrap(json.data(using: .utf8))
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        XCTAssertThrowsError(try decoder.decode(Transcript.self, from: data))
    }

    func testApplyFullTextEditNormalizesCRLineEndingsAcrossFullTextAndSegments() {
        var transcript = Transcript(
            sourceFileName: "crlf.wav",
            fullText: "alpha\r\nbravo",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 1, text: "alpha"),
                TranscriptSegment(startTime: 1, endTime: 2, text: "bravo"),
            ]
        )

        transcript.applyFullTextEdit("first\r\nsecond\rthird")

        XCTAssertEqual(transcript.fullText, "first\nsecond\nthird")
        XCTAssertFalse(transcript.fullText.contains("\r"))
        XCTAssertTrue(transcript.segments.allSatisfy { !$0.text.contains("\r") })
        XCTAssertEqual(transcript.segments.map(\.text).joined(separator: "\n"), transcript.fullText)

        var singleSegment = Transcript(
            sourceFileName: "single.wav",
            fullText: "old",
            segments: [TranscriptSegment(startTime: 0, endTime: 1, text: "old")]
        )
        singleSegment.applyFullTextEdit("one\r\ntwo")
        XCTAssertEqual(singleSegment.fullText, "one\ntwo")
        XCTAssertEqual(singleSegment.segments.map(\.text), ["one\ntwo"])

        var withoutSegments = Transcript(sourceFileName: "plain.wav", fullText: "old", segments: [])
        withoutSegments.applyFullTextEdit("one\rtwo")
        XCTAssertEqual(withoutSegments.fullText, "one\ntwo")
    }

    func testApplyFullTextEditSingleLineDistributesAcrossSegmentsWithoutCharacterArray() {
        var ascii = Transcript(
            sourceFileName: "en.wav",
            fullText: "one two three",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 1, text: "alpha"),
                TranscriptSegment(startTime: 1, endTime: 2, text: "bravo"),
                TranscriptSegment(startTime: 2, endTime: 3, text: "charlie"),
            ]
        )
        ascii.applyFullTextEdit("Hello   Swift   today")
        XCTAssertEqual(ascii.fullText, "Hello   Swift   today")
        XCTAssertEqual(ascii.segments.map(\.text), ["Hello", "Swift", "today"])

        var cjkAndEmoji = Transcript(
            sourceFileName: "ja.wav",
            fullText: "",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 2, text: ""),
                TranscriptSegment(startTime: 2, endTime: 4, text: ""),
            ]
        )
        cjkAndEmoji.applyFullTextEdit("👨‍👩‍👧‍👦こんにちは世界🇯🇵")
        XCTAssertEqual(cjkAndEmoji.segments.map(\.text).joined(), "👨‍👩‍👧‍👦こんにちは世界🇯🇵")
        XCTAssertFalse(cjkAndEmoji.segments[0].text.isEmpty)
        XCTAssertFalse(cjkAndEmoji.segments[1].text.isEmpty)

        var whitespaceOnly = Transcript(
            sourceFileName: "ws.wav",
            fullText: "a",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 1, text: "a"),
                TranscriptSegment(startTime: 1, endTime: 2, text: "b"),
            ]
        )
        whitespaceOnly.applyFullTextEdit("     ")
        XCTAssertEqual(whitespaceOnly.segments.map(\.text), ["", ""])
    }

    func testApplyFullTextEditToEmptyRemovesEmptySegments() {
        var transcript = Transcript(
            sourceFileName: "empty.wav",
            fullText: "first\nsecond",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 1, text: "first"),
                TranscriptSegment(startTime: 1, endTime: 2, text: "second"),
            ]
        )

        transcript.applyFullTextEdit("")

        XCTAssertEqual(transcript.fullText, "")
        XCTAssertTrue(transcript.segments.isEmpty)
        XCTAssertEqual(
            Transcript.canonicalSegmentTextAndLocations(for: transcript.segments.map(\.text)).text,
            transcript.fullText
        )
    }

    func testLocateSegmentTextOffsetsRejectsAmbiguousEmptySegmentInNonCanonicalText() {
        var transcript = Transcript(
            sourceFileName: "ambiguous.wav",
            fullText: "a\nb",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 1, text: "a"),
                TranscriptSegment(startTime: 1, endTime: 2, text: "b"),
                TranscriptSegment(startTime: 2, endTime: 3, text: ""),
            ]
        )

        XCTAssertNil(transcript.locateSegmentTextOffsets())

        let preserved = transcript.applySegmentTextEdit(at: 2, newText: "c", preservingLocation: nil)
        XCTAssertFalse(preserved)
        XCTAssertEqual(transcript.segments.map(\.text), ["a", "b", "c"])
        XCTAssertEqual(transcript.fullText, "a\nb\nc")
    }

    func testApplyFullTextEditSingleLineHandlesExtremeTimeWeights() {
        var transcript = Transcript(
            sourceFileName: "extreme.wav",
            fullText: "",
            segments: [
                TranscriptSegment(startTime: -1e308, endTime: 1e308, text: ""),
                TranscriptSegment(startTime: -1e308, endTime: 1e308, text: ""),
            ]
        )

        transcript.applyFullTextEdit("hello world")

        XCTAssertEqual(transcript.fullText, "hello world")
        XCTAssertEqual(transcript.segments.map(\.text).joined(), "helloworld")
        XCTAssertFalse(transcript.segments[0].text.isEmpty)
        XCTAssertFalse(transcript.segments[1].text.isEmpty)
    }
}
