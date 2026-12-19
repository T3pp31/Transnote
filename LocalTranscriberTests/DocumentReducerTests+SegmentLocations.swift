import XCTest

@testable import LocalTranscriber

extension DocumentReducerTests {
    func testNonEmptySegmentEditPreservesExtraFullTextLinesWhenEmptySegmentExists() throws {
        var state = DocumentState()
        let transcript = Transcript(
            sourceFileName: "audio.wav",
            fullText: "a\nEXTRA\nb",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 10, text: "a"),
                TranscriptSegment(startTime: 10, endTime: 20, text: ""),
                TranscriptSegment(startTime: 20, endTime: 30, text: "b"),
            ]
        )
        _ = DocumentReducer.reduce(&state, event: .restore(transcript))
        let firstID = try XCTUnwrap(state.currentTranscript?.segments[0].id)
        let lastID = try XCTUnwrap(state.currentTranscript?.segments[2].id)

        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: firstID, text: "A"))
        XCTAssertEqual(state.transcriptText, "A\nEXTRA\nb")

        // 別セグメントへ移って確定しても、Full Text 側だけにある EXTRA 行を失わない。
        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: lastID, text: "b"))

        XCTAssertEqual(state.currentTranscript?.segments.map(\.text), ["A", "", "b"])
        XCTAssertEqual(state.currentTranscript?.fullText, "A\nEXTRA\nb")
    }

    func testSegmentLocationsRemainCachedWhenEditIntroducesDuplicateText() throws {
        var state = DocumentState()
        let transcript = Transcript(
            sourceFileName: "audio.wav",
            fullText: "a\nx\nEXTRA\nb",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 10, text: "a"),
                TranscriptSegment(startTime: 10, endTime: 20, text: "x"),
                TranscriptSegment(startTime: 20, endTime: 30, text: "b"),
            ]
        )
        _ = DocumentReducer.reduce(&state, event: .restore(transcript))
        let firstID = try XCTUnwrap(state.currentTranscript?.segments[0].id)
        let middleID = try XCTUnwrap(state.currentTranscript?.segments[1].id)
        let lastID = try XCTUnwrap(state.currentTranscript?.segments[2].id)

        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: middleID, text: "b"))
        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: lastID, text: "B"))
        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: firstID, text: "a"))

        // 位置は編集前に確定しているため、編集で b が重複しても後続 b を再検索せず、EXTRA 行を保持する。
        XCTAssertEqual(state.currentTranscript?.segments.map(\.text), ["a", "b", "B"])
        XCTAssertEqual(state.currentTranscript?.fullText, "a\nb\nEXTRA\nB")
    }

    func testRepeatedSegmentTextKeepsFullTextFormattingWhenOrderedLocationsAreUnique() throws {
        var state = DocumentState()
        let transcript = Transcript(
            sourceFileName: "audio.wav",
            fullText: "same\n\nEXTRA\nsame",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 10, text: ""),
                TranscriptSegment(startTime: 10, endTime: 20, text: "same"),
                TranscriptSegment(startTime: 20, endTime: 30, text: "same"),
            ]
        )
        _ = DocumentReducer.reduce(&state, event: .restore(transcript))
        let firstNonemptyID = try XCTUnwrap(state.currentTranscript?.segments[1].id)

        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: firstNonemptyID, text: "S"))

        XCTAssertEqual(state.transcriptText, "S\n\nEXTRA\nsame")
    }

    func testRepeatedSegmentTextFallsBackWhenOrderedLocationsAreAmbiguous() throws {
        var state = DocumentState()
        let transcript = Transcript(
            sourceFileName: "audio.wav",
            fullText: "same\nEXTRA\nsame\nsame",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 10, text: ""),
                TranscriptSegment(startTime: 10, endTime: 20, text: "same"),
                TranscriptSegment(startTime: 20, endTime: 30, text: "same"),
            ]
        )
        _ = DocumentReducer.reduce(&state, event: .restore(transcript))
        let firstNonemptyID = try XCTUnwrap(state.currentTranscript?.segments[1].id)

        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: firstNonemptyID, text: "S"))

        XCTAssertEqual(state.transcriptText, "\nS\nsame")
    }

    func testCombiningCharacterInExtraFullTextLineDoesNotCountAsSegmentDuplicate() throws {
        var state = DocumentState()
        let transcript = Transcript(
            sourceFileName: "audio.wav",
            fullText: "e\ne\u{301}\nEXTRA",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 10, text: ""),
                TranscriptSegment(startTime: 10, endTime: 20, text: "e"),
            ]
        )
        _ = DocumentReducer.reduce(&state, event: .restore(transcript))
        let segmentID = try XCTUnwrap(state.currentTranscript?.segments[1].id)

        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: segmentID, text: "E"))

        XCTAssertEqual(state.transcriptText, "E\ne\u{301}\nEXTRA")
    }

    func testClearingLastNonemptySegmentStillCountsExtraFullTextLineAsNonempty() throws {
        var state = DocumentState()
        let transcript = Transcript(
            sourceFileName: "audio.wav",
            fullText: "EXTRA\nb",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 10, text: ""),
                TranscriptSegment(startTime: 10, endTime: 20, text: ""),
                TranscriptSegment(startTime: 20, endTime: 30, text: "b"),
            ]
        )
        _ = DocumentReducer.reduce(&state, event: .restore(transcript))
        let lastID = try XCTUnwrap(state.currentTranscript?.segments[2].id)

        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: lastID, text: ""))

        XCTAssertEqual(state.transcriptText, "EXTRA\n")
        XCTAssertTrue(state.hasNonEmptyTranscriptText)
    }

    func testSegmentLocationsRemainCachedWhenEditMakesOrderedLocationsAmbiguous() throws {
        var state = DocumentState()
        let transcript = Transcript(
            sourceFileName: "audio.wav",
            fullText: "a\nb\nx\nEXTRA\nc",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 10, text: "a"),
                TranscriptSegment(startTime: 10, endTime: 20, text: "x"),
                TranscriptSegment(startTime: 20, endTime: 30, text: "c"),
            ]
        )
        _ = DocumentReducer.reduce(&state, event: .restore(transcript))
        let firstID = try XCTUnwrap(state.currentTranscript?.segments[0].id)
        let middleID = try XCTUnwrap(state.currentTranscript?.segments[1].id)
        let lastID = try XCTUnwrap(state.currentTranscript?.segments[2].id)

        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: middleID, text: "b"))
        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: lastID, text: "C"))
        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: firstID, text: "a"))

        XCTAssertEqual(state.currentTranscript?.segments.map(\.text), ["a", "b", "C"])
        XCTAssertEqual(state.currentTranscript?.fullText, "a\nb\nb\nEXTRA\nC")
    }

    func testClearedDeterminateSegmentCanBeEditedAgainAtSameFullTextPosition() throws {
        var state = DocumentState()
        let transcript = Transcript(
            sourceFileName: "audio.wav",
            fullText: "a\nEXTRA\nb",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 10, text: "a"),
                TranscriptSegment(startTime: 10, endTime: 20, text: ""),
                TranscriptSegment(startTime: 20, endTime: 30, text: "b"),
            ]
        )
        _ = DocumentReducer.reduce(&state, event: .restore(transcript))
        let firstID = try XCTUnwrap(state.currentTranscript?.segments[0].id)
        let lastID = try XCTUnwrap(state.currentTranscript?.segments[2].id)

        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: lastID, text: ""))
        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: firstID, text: "a"))
        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: lastID, text: "B"))

        XCTAssertEqual(state.transcriptText, "a\nEXTRA\nB")
    }

    func testFallbackEditingContextUsesLatestSegmentTextsAfterCommit() throws {
        var state = DocumentState()
        let transcript = Transcript(
            sourceFileName: "audio.wav",
            fullText: "a\nEXTRA\nb",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 10, text: "a"),
                TranscriptSegment(startTime: 10, endTime: 20, text: ""),
                TranscriptSegment(startTime: 20, endTime: 30, text: "b"),
            ]
        )
        _ = DocumentReducer.reduce(&state, event: .restore(transcript))
        let firstID = try XCTUnwrap(state.currentTranscript?.segments[0].id)
        let emptyID = try XCTUnwrap(state.currentTranscript?.segments[1].id)
        let lastID = try XCTUnwrap(state.currentTranscript?.segments[2].id)

        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: firstID, text: "A"))
        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: lastID, text: "b"))
        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: emptyID, text: "X"))

        XCTAssertEqual(state.transcriptText, "A\nX\nb")
    }

    func testCumulativeUTF8DeltasKeepLaterSegmentEditingBoundaries() throws {
        var state = DocumentState()
        let transcript = Transcript(
            sourceFileName: "audio.wav",
            fullText: "aaa\nbbb\nccc",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 10, text: "aaa"),
                TranscriptSegment(startTime: 10, endTime: 20, text: "bbb"),
                TranscriptSegment(startTime: 20, endTime: 30, text: "ccc"),
            ]
        )
        _ = DocumentReducer.reduce(&state, event: .restore(transcript))
        let firstID = try XCTUnwrap(state.currentTranscript?.segments[0].id)
        let secondID = try XCTUnwrap(state.currentTranscript?.segments[1].id)
        let thirdID = try XCTUnwrap(state.currentTranscript?.segments[2].id)

        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: firstID, text: "あいう"))
        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: secondID, text: "x"))
        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: thirdID, text: "C"))

        let committedText = "あいう\nx\nC"
        XCTAssertEqual(state.transcriptText, committedText)
        _ = DocumentReducer.reduce(&state, event: .updateFullText(committedText))
        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: secondID, text: "y"))

        XCTAssertEqual(state.transcriptText, "あいう\ny\nC")
        _ = DocumentReducer.reduce(&state, event: .updateFullText("あいう\ny\nC"))
        XCTAssertEqual(state.currentTranscript?.segments.map(\.text), ["あいう", "y", "C"])
        XCTAssertEqual(state.currentTranscript?.fullText, "あいう\ny\nC")
    }

    func testCanonicallyEquivalentSegmentTextWithDifferentUTF8IsNotTreatedAsRedelivery() throws {
        var state = DocumentState()
        let transcript = Transcript(
            sourceFileName: "audio.wav",
            fullText: "first\nsecond",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 10, text: "first"),
                TranscriptSegment(startTime: 10, endTime: 20, text: "second"),
            ]
        )
        _ = DocumentReducer.reduce(&state, event: .completeTranscription(transcript))
        let firstID = try XCTUnwrap(state.currentTranscript?.segments[0].id)
        let precomposed = "\u{00e9}"
        let decomposed = "e\u{0301}"
        XCTAssertEqual(precomposed, decomposed)
        XCTAssertFalse(precomposed.utf8.elementsEqual(decomposed.utf8))

        XCTAssertEqual(
            DocumentReducer.reduce(&state, event: .updateSegmentText(id: firstID, text: precomposed)),
            .changed
        )
        XCTAssertEqual(
            DocumentReducer.reduce(&state, event: .updateSegmentText(id: firstID, text: decomposed)),
            .changed
        )
        XCTAssertEqual(state.activeSegmentDraftText, decomposed)
    }

    func testCanonicallyEquivalentFullTextWithDifferentUTF8IsReapplied() {
        var state = DocumentState()
        let precomposed = "\u{00e9}"
        let decomposed = "e\u{0301}"
        let transcript = Transcript(
            sourceFileName: "audio.wav",
            fullText: decomposed,
            segments: [TranscriptSegment(startTime: 0, endTime: 10, text: decomposed)]
        )
        _ = DocumentReducer.reduce(&state, event: .completeTranscription(transcript))

        let effect = DocumentReducer.reduce(&state, event: .updateFullText(precomposed))

        XCTAssertEqual(effect, .changed)
        XCTAssertEqual(Array(state.transcriptText.utf8), Array(precomposed.utf8))
        XCTAssertTrue(state.currentTranscript?.fullText.utf8.elementsEqual(precomposed.utf8) == true)
        XCTAssertTrue(state.currentTranscript?.segments.first?.text.utf8.elementsEqual(precomposed.utf8) == true)
    }
}
