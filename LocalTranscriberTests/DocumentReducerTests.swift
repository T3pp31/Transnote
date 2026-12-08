import XCTest
@testable import LocalTranscriber

final class DocumentReducerTests: XCTestCase {
    func testCompleteTranscriptionSetsPresentedTextBaselineAndEditingMode() {
        var state = DocumentState()
        let transcript = makeTranscript(segmentTexts: ["  "])

        let effect = DocumentReducer.reduce(
            &state,
            event: .completeTranscription(transcript, presentedText: "presented")
        )

        XCTAssertEqual(effect, .changed)
        XCTAssertEqual(state.currentTranscript?.id, transcript.id)
        XCTAssertEqual(state.transcriptText, "presented")
        XCTAssertEqual(state.baselineTranscriptText, "presented")
        XCTAssertTrue(state.isEditingTranscript)
        XCTAssertTrue(state.hasNonEmptyTranscriptText)
    }

    func testUpdateFullTextSynchronizesTranscriptSegments() {
        var state = DocumentState()
        let transcript = makeTranscript(segmentTexts: ["first", "second"])
        _ = DocumentReducer.reduce(&state, event: .completeTranscription(transcript, presentedText: "first\nsecond"))

        _ = DocumentReducer.reduce(&state, event: .updateFullText("first edited\nsecond"))

        XCTAssertEqual(state.transcriptText, "first edited\nsecond")
        XCTAssertEqual(state.currentTranscript?.fullText, "first edited\nsecond")
        XCTAssertEqual(state.currentTranscript?.segments.map(\.text), ["first edited", "second"])
    }

    func testSegmentDraftEditsFullTextWithoutCopyingTranscriptUntilCommit() throws {
        var state = DocumentState()
        let transcript = makeTranscript(segmentTexts: ["first", "second"])
        _ = DocumentReducer.reduce(&state, event: .completeTranscription(transcript, presentedText: "first\nsecond"))
        let segmentID = try XCTUnwrap(state.currentTranscript?.segments[0].id)

        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: segmentID, text: "first edit"))

        XCTAssertEqual(state.activeSegmentDraftID, segmentID)
        XCTAssertEqual(state.activeSegmentDraftText, "first edit")
        XCTAssertEqual(state.transcriptText, "first edit\nsecond")
        XCTAssertEqual(state.currentTranscript?.fullText, "first edit\nsecond")
        XCTAssertTrue(state.hasSegmentTextEdits)

        _ = DocumentReducer.reduce(&state, event: .setTranscriptText("replacement"))

        XCTAssertNil(state.activeSegmentDraftID)
        XCTAssertEqual(state.transcriptText, "replacement")
        XCTAssertEqual(state.currentTranscript?.segments[0].text, "first edit")
        XCTAssertEqual(state.currentTranscript?.fullText, "first edit\nsecond")
    }

    func testSwitchingSegmentCommitsPreviousDraft() throws {
        var state = DocumentState()
        let transcript = makeTranscript(segmentTexts: ["first", "second"])
        _ = DocumentReducer.reduce(&state, event: .completeTranscription(transcript, presentedText: "first\nsecond"))
        let firstID = try XCTUnwrap(state.currentTranscript?.segments[0].id)
        let secondID = try XCTUnwrap(state.currentTranscript?.segments[1].id)

        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: firstID, text: "first edit"))
        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: secondID, text: "second edit"))

        XCTAssertEqual(state.activeSegmentDraftID, secondID)
        XCTAssertEqual(state.transcriptText, "first edit\nsecond edit")
        XCTAssertEqual(state.currentTranscript?.segments.map(\.text), ["first edit", "second edit"])
    }

    func testResetForNewContentClearsTranscriptBaselineAndEditingState() {
        var state = DocumentState()
        let transcript = makeTranscript(segmentTexts: ["text"])
        _ = DocumentReducer.reduce(&state, event: .restore(transcript))

        _ = DocumentReducer.reduce(&state, event: .resetForNewContent)

        XCTAssertNil(state.currentTranscript)
        XCTAssertEqual(state.transcriptText, "")
        XCTAssertEqual(state.baselineTranscriptText, "")
        XCTAssertFalse(state.isEditingTranscript)
        XCTAssertFalse(state.hasSegmentTextEdits)
        XCTAssertFalse(state.hasNonEmptyTranscriptText)
    }

    func testWhitespaceOnlyTranscriptIsNotExportableContent() {
        var state = DocumentState()

        _ = DocumentReducer.reduce(&state, event: .setTranscriptText("  \n\t"))

        XCTAssertEqual(state.transcriptText, "  \n\t")
        XCTAssertFalse(state.hasNonEmptyTranscriptText)
    }

    private func makeTranscript(segmentTexts: [String]) -> Transcript {
        let segments = segmentTexts.enumerated().map { index, text in
            TranscriptSegment(
                startTime: TimeInterval(index * 10),
                endTime: TimeInterval((index + 1) * 10),
                text: text
            )
        }
        return Transcript(
            sourceFileName: "audio.wav",
            fullText: segmentTexts.joined(separator: "\n"),
            segments: segments
        )
    }
}
