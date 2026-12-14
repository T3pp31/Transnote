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

    func testApplyFullTextEditKeepsSharedSegmentStorageWhenNoSegmentTextChanges() {
        func sharesStorage(_ lhs: [TranscriptSegment], _ rhs: [TranscriptSegment]) -> Bool {
            lhs.withUnsafeBufferPointer { lhsBuffer in
                rhs.withUnsafeBufferPointer { $0.baseAddress == lhsBuffer.baseAddress }
            }
        }
        func makeTranscript(fullText: String, segmentTexts: [String]) -> Transcript {
            let segments = segmentTexts.enumerated().map { index, text in
                TranscriptSegment(startTime: TimeInterval(index), endTime: TimeInterval(index + 1), text: text)
            }
            return Transcript(sourceFileName: "cow.wav", fullText: fullText, segments: segments)
        }
        let unchangedCases: [(label: String, fullText: String, segmentTexts: [String])] = [
            ("行数が一致する複数行", "一行目\n二行目\n三行目", ["一行目", "二行目", "三行目"]),
            ("全文を消去済み", "", ["", "", ""]),
            ("単一セグメント", "single", ["single"]),
            ("単一行の配分", "Hello Swift today", ["Hello", "Swift", "today"]),
            ("行削除後の再適用", "先頭\n末尾", ["先頭", "", "末尾"]),
        ]
        for testCase in unchangedCases {
            var transcript = makeTranscript(fullText: testCase.fullText, segmentTexts: testCase.segmentTexts)
            let heldSegments = transcript.segments

            transcript.applyFullTextEdit(testCase.fullText)

            XCTAssertEqual(transcript.fullText, testCase.fullText, testCase.label)
            XCTAssertEqual(transcript.segments.map(\.text), testCase.segmentTexts, testCase.label)
            // 同じ値を代入しないため、保持中のスナップショットと配列バッファを共有したままになる。
            XCTAssertTrue(sharesStorage(transcript.segments, heldSegments), testCase.label)
        }

        var edited = makeTranscript(fullText: "一行目\n二行目\n三行目", segmentTexts: ["一行目", "二行目", "三行目"])
        let heldSegments = edited.segments
        edited.applyFullTextEdit("一行目\n編集後\n三行目")
        XCTAssertEqual(edited.segments.map(\.text), ["一行目", "編集後", "三行目"])
        XCTAssertEqual(edited.segments.map(\.id), heldSegments.map(\.id))
        XCTAssertEqual(heldSegments.map(\.text), ["一行目", "二行目", "三行目"], "保持中のスナップショットは変更しない")
    }

    func testFullTextEditTracksByteDistinctUnicodeNormalizationForSegmentLocations() {
        let composed = "\u{00E9}"
        let decomposed = "e\u{0301}"
        var transcript = Transcript(
            sourceFileName: "unicode.wav",
            fullText: "\(composed)\nend",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 1, text: composed),
                TranscriptSegment(startTime: 1, endTime: 2, text: "end"),
            ]
        )

        transcript.applyFullTextEdit("\(decomposed)\ninserted\nend")

        let expectedFirstSegment = "\(decomposed)\ninserted"
        XCTAssertEqual(Array(transcript.segments[0].text.utf8), Array(expectedFirstSegment.utf8))
        XCTAssertEqual(transcript.segments[1].text, "end")

        let locations = transcript.locateSegmentTextOffsets()
        let canonical = Transcript.canonicalSegmentTextAndLocations(for: transcript.segments.map(\.text))
        XCTAssertEqual(locations?.map(\.startUTF8Offset), canonical.locations.map(\.startUTF8Offset))
        XCTAssertEqual(locations?.map(\.utf8Length), canonical.locations.map(\.utf8Length))
        XCTAssertTrue(transcript.applySegmentTextEdit(at: 1, newText: "edited", preservingLocation: locations?[1]))
        XCTAssertEqual(Array(transcript.fullText.utf8), Array("\(decomposed)\ninserted\nedited".utf8))
    }

    func testFullTextEditUpdatesByteDistinctUnicodeNormalizationWhenLineCountIsUnchanged() {
        let composed = "\u{00E9}"
        let decomposed = "e\u{0301}"
        var transcript = Transcript(
            sourceFileName: "unicode-same-count.wav",
            fullText: "\(composed)\nend",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 1, text: composed),
                TranscriptSegment(startTime: 1, endTime: 2, text: "end"),
            ]
        )

        transcript.applyFullTextEdit("\(decomposed)\nend")

        XCTAssertEqual(Array(transcript.segments[0].text.utf8), Array(decomposed.utf8))
        XCTAssertEqual(transcript.segments[1].text, "end")
        let locations = transcript.locateSegmentTextOffsets()
        let canonical = Transcript.canonicalSegmentTextAndLocations(for: transcript.segments.map(\.text))
        XCTAssertEqual(locations?.map(\.startUTF8Offset), canonical.locations.map(\.startUTF8Offset))
    }

    func testFullTextEditPreservesTimingOfByteDistinctUnicodeSuffixAnchorWhenDeletingLine() {
        let composed = "\u{00E9}"
        let decomposed = "e\u{0301}"
        var transcript = Transcript(
            sourceFileName: "unicode-delete.wav",
            fullText: "keep\ndelete\n\(composed)",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 1, text: "keep"),
                TranscriptSegment(startTime: 1, endTime: 2, text: "delete"),
                TranscriptSegment(startTime: 2, endTime: 3, text: composed),
            ]
        )

        transcript.applyFullTextEdit("keep\n\(decomposed)")

        XCTAssertEqual(transcript.segments.map(\.text), ["keep", "", decomposed])
        XCTAssertEqual(Array(transcript.segments[2].text.utf8), Array(decomposed.utf8))
        XCTAssertEqual(transcript.segments[2].startTime, 2)
        XCTAssertEqual(transcript.segments[2].endTime, 3)
    }

    func testSegmentLocationLookupRejectsByteDistinctUnicodeFallbackMatch() {
        let composed = "\u{00E9}"
        let decomposed = "e\u{0301}"
        let transcript = Transcript(
            sourceFileName: "unicode-mismatch.wav",
            fullText: "\(composed)\nend",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 1, text: decomposed),
                TranscriptSegment(startTime: 1, endTime: 2, text: "end"),
            ]
        )

        XCTAssertNil(transcript.locateSegmentTextOffsets())
    }

    func testSegmentEditOnEmptySegmentOfNonCanonicalFullTextRebuildsCanonicalText() {
        var transcript = Transcript(
            sourceFileName: "gap.wav",
            fullText: "one\ntwo\nthree",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 1, text: "one"),
                TranscriptSegment(startTime: 1, endTime: 2, text: "two"),
                TranscriptSegment(startTime: 2, endTime: 3, text: "three"),
            ]
        )
        transcript.applyFullTextEdit("a\nb")
        XCTAssertEqual(transcript.fullText, "a\nb")
        XCTAssertEqual(transcript.segments.map(\.text), ["a", "b", ""])

        // 改行結合と一致しない本文では、空セグメントの挿入位置を確定扱いしない。
        let locations = transcript.locateSegmentTextOffsets()
        XCTAssertNil(locations)

        let preservedRange = transcript.applySegmentTextEdit(
            at: 2, newText: "c", preservingLocation: locations?[2])

        XCTAssertFalse(preservedRange)
        XCTAssertEqual(transcript.segments.map(\.text), ["a", "b", "c"])
        XCTAssertEqual(transcript.fullText, "a\nb\nc")
        XCTAssertEqual(
            transcript.fullText,
            Transcript.canonicalSegmentTextAndLocations(for: transcript.segments.map(\.text)).text
        )

        // 改行結合と一致する本文では、空セグメントも区切り改行の間に配置して範囲を保持する。
        var canonical = Transcript(
            sourceFileName: "canonical.wav",
            fullText: "a\n\nc",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 1, text: "a"),
                TranscriptSegment(startTime: 1, endTime: 2, text: ""),
                TranscriptSegment(startTime: 2, endTime: 3, text: "c"),
            ]
        )
        let canonicalLocations = canonical.locateSegmentTextOffsets()
        XCTAssertEqual(canonicalLocations?.map(\.startUTF8Offset), [0, 2, 3])
        XCTAssertTrue(
            canonical.applySegmentTextEdit(at: 1, newText: "b", preservingLocation: canonicalLocations?[1]))
        XCTAssertEqual(canonical.fullText, "a\nb\nc")
    }

    func testApplyFullTextEditSingleLineFallsBackToEvenSplitForExtremeSegmentTimes() {
        let evenSplitCases: [(label: String, times: [(start: TimeInterval, end: TimeInterval)])] = [
            ("差分が +inf になる", [(-1e308, 1e308), (1, 2)]),
            ("重みの合計がオーバーフローする", [(-1e308, 0), (0, 1e308)]),
            ("開始時刻が NaN", [(.nan, 1), (1, 2)]),
            ("終了時刻が +inf", [(0, .infinity), (1, 2)]),
            ("最後のセグメントだけ +inf", [(0, 1), (1, .infinity)]),
        ]
        for testCase in evenSplitCases {
            var transcript = Transcript(
                sourceFileName: "extreme.wav",
                fullText: "",
                segments: testCase.times.map { TranscriptSegment(startTime: $0.start, endTime: $0.end, text: "") }
            )

            transcript.applyFullTextEdit("abc def")

            XCTAssertEqual(transcript.fullText, "abc def", testCase.label)
            XCTAssertEqual(transcript.segments.map(\.text), ["abc", "def"], testCase.label)
        }

        // 合計は有限でも文字数との積がオーバーフローする重みでは、比率から分割位置を求める。
        var hugeDurations = Transcript(
            sourceFileName: "huge.wav",
            fullText: "",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 8e307, text: ""),
                TranscriptSegment(startTime: 8e307, endTime: 1.6e308, text: ""),
            ]
        )
        hugeDurations.applyFullTextEdit("abcdefghi jklmnopqrs")
        XCTAssertEqual(hugeDurations.segments.map(\.text), ["abcdefghi", "jklmnopqrs"])
    }
}
