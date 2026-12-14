import XCTest

@testable import LocalTranscriber

final class DocumentReducerTests: XCTestCase {
    func testCompleteTranscriptionSetsPresentedTextBaselineAndEditingMode() {
        var state = DocumentState()
        let transcript = makeTranscript(segmentTexts: ["  "])

        let effect = DocumentReducer.reduce(
            &state,
            event: .completeTranscription(synchronized(transcript, to: "presented"))
        )

        XCTAssertEqual(effect, .changed)
        XCTAssertEqual(state.currentTranscript?.id, transcript.id)
        XCTAssertEqual(state.transcriptText, "presented")
        XCTAssertEqual(state.baselineTranscriptText, "presented")
        XCTAssertFalse(state.isEditingTranscript)
        XCTAssertTrue(state.hasNonEmptyTranscriptText)
        XCTAssertEqual(state.currentTranscript?.fullText, "presented")
        XCTAssertEqual(state.currentTranscript?.segments.map(\.text), ["presented"])
    }

    func testCompleteTranscriptionWithNoSegmentsStartsEditing() {
        var state = DocumentState()

        _ = DocumentReducer.reduce(
            &state,
            event: .completeTranscription(makeTranscript(segmentTexts: []))
        )

        XCTAssertEqual(state.displaySegments?.count, 0)
        XCTAssertTrue(state.isEditingTranscript)
    }

    func testUpdateFullTextSynchronizesTranscriptSegments() {
        var state = DocumentState()
        let transcript = makeTranscript(segmentTexts: ["first", "second"])
        _ = DocumentReducer.reduce(&state, event: .completeTranscription(transcript))

        _ = DocumentReducer.reduce(&state, event: .updateTranscriptText("first edited\nsecond"))

        XCTAssertEqual(state.transcriptText, "first edited\nsecond")
        XCTAssertEqual(state.currentTranscript?.fullText, "first edited\nsecond")
        XCTAssertEqual(state.currentTranscript?.segments.map(\.text), ["first edited", "second"])
    }

    func testFullTextEditCommitsDraftAndSynchronizesTranscript() throws {
        var state = DocumentState()
        let transcript = makeTranscript(segmentTexts: ["first", "second"])
        _ = DocumentReducer.reduce(&state, event: .completeTranscription(transcript))
        let segmentID = try XCTUnwrap(state.currentTranscript?.segments[0].id)

        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: segmentID, text: "first edit"))

        XCTAssertEqual(state.activeSegmentDraftID, segmentID)
        XCTAssertEqual(state.activeSegmentDraftText, "first edit")
        XCTAssertEqual(state.transcriptText, "first edit\nsecond")
        XCTAssertEqual(state.currentTranscript?.fullText, "first edit\nsecond")
        XCTAssertTrue(state.hasSegmentTextEdits)

        _ = DocumentReducer.reduce(&state, event: .updateTranscriptText("replacement"))

        XCTAssertNil(state.activeSegmentDraftID)
        XCTAssertEqual(state.transcriptText, "replacement")
        XCTAssertEqual(state.currentTranscript?.segments[0].text, "replace")
        XCTAssertEqual(state.currentTranscript?.fullText, "replacement")
    }

    func testSwitchingSegmentCommitsPreviousDraft() throws {
        var state = DocumentState()
        let transcript = makeTranscript(segmentTexts: ["first", "second"])
        _ = DocumentReducer.reduce(&state, event: .completeTranscription(transcript))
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

    func testPrepareTranscriptionClearsTranscriptAndEditingStateWhilePreservingBaseline() throws {
        var state = DocumentState()
        let transcript = makeTranscript(segmentTexts: ["first", "second"])
        _ = DocumentReducer.reduce(&state, event: .completeTranscription(transcript))
        let firstID = try XCTUnwrap(state.currentTranscript?.segments[0].id)
        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: firstID, text: "first edit"))

        _ = DocumentReducer.reduce(&state, event: .prepareTranscription)

        XCTAssertNil(state.currentTranscript)
        XCTAssertEqual(state.transcriptText, "")
        XCTAssertEqual(state.baselineTranscriptText, "first\nsecond")
        XCTAssertFalse(state.isEditingTranscript)
        XCTAssertFalse(state.hasSegmentTextEdits)
        XCTAssertFalse(state.hasNonEmptyTranscriptText)
        XCTAssertNil(state.activeSegmentDraftID)
    }

    func testCompleteTranscriptionResetsSegmentEditFlag() throws {
        var state = DocumentState()
        let firstTranscript = makeTranscript(segmentTexts: ["first"])
        _ = DocumentReducer.reduce(&state, event: .completeTranscription(firstTranscript))
        let segmentID = try XCTUnwrap(state.currentTranscript?.segments[0].id)
        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: segmentID, text: "edited"))
        XCTAssertTrue(state.hasSegmentTextEdits)

        let nextTranscript = makeTranscript(segmentTexts: ["next"])
        _ = DocumentReducer.reduce(&state, event: .completeTranscription(nextTranscript))

        XCTAssertFalse(state.hasSegmentTextEdits)
        XCTAssertNil(state.activeSegmentDraftID)
        XCTAssertNil(state.activeSegmentDraftText)
        XCTAssertEqual(state.currentTranscript?.id, nextTranscript.id)
        XCTAssertEqual(state.currentTranscript?.fullText, "next")
        XCTAssertEqual(state.currentTranscript?.segments.map(\.text), ["next"])
        XCTAssertEqual(state.transcriptText, "next")
        XCTAssertEqual(state.baselineTranscriptText, "next")
    }

    func testCompleteTranscriptionSynchronizesSegmentsToPresentedText() {
        var state = DocumentState()
        let transcript = makeTranscript(segmentTexts: [" unsanitized ", "tail"])

        _ = DocumentReducer.reduce(
            &state,
            event: .completeTranscription(
                synchronized(transcript, to: "sanitized text"))
        )

        XCTAssertEqual(state.currentTranscript?.fullText, "sanitized text")
        XCTAssertEqual(state.currentTranscript?.segments.count, 2)
        XCTAssertEqual(state.currentTranscript?.segments.map(\.text), ["sanitized", "text"])
        XCTAssertEqual(state.transcriptText, "sanitized text")
        XCTAssertEqual(state.baselineTranscriptText, "sanitized text")
    }

    func testSegmentEditPreservesSeparatorsInFullText() throws {
        var state = DocumentState()
        let transcript = makeTranscript(segmentTexts: ["Hello", "world", "today"])
        _ = DocumentReducer.reduce(
            &state,
            event: .completeTranscription(
                synchronized(transcript, to: "Hello world today"))
        )
        let secondID = try XCTUnwrap(state.currentTranscript?.segments[1].id)

        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: secondID, text: "Swift"))

        XCTAssertEqual(state.transcriptText, "Hello Swift today")
        XCTAssertEqual(state.currentTranscript?.fullText, "Hello Swift today")
        XCTAssertEqual(state.currentTranscript?.segments.map(\.text), ["Hello", "Swift", "today"])
    }

    func testCompleteTranscriptionDoesNotReapplyPresentedTextSynchronization() {
        var state = DocumentState()
        let transcript = synchronized(
            makeTranscript(segmentTexts: ["a", "a b c d e f g h"]),
            to: "a b c d e f g h"
        )
        let expectedSegments = transcript.segments.map(\.text)

        _ = DocumentReducer.reduce(
            &state,
            event: .completeTranscription(transcript)
        )

        XCTAssertEqual(state.currentTranscript?.segments.map(\.text), expectedSegments)
        XCTAssertEqual(state.currentTranscript?.fullText, "a b c d e f g h")
    }

    func testCompleteTranscriptionWithEmptyPresentedTextStartsEditing() {
        var state = DocumentState()
        let transcript = synchronized(makeTranscript(segmentTexts: ["first", "second"]), to: "")

        _ = DocumentReducer.reduce(
            &state,
            event: .completeTranscription(transcript)
        )

        XCTAssertEqual(state.currentTranscript?.fullText, "")
        XCTAssertEqual(state.currentTranscript?.segments.map(\.text), [])
        XCTAssertTrue(state.isEditingTranscript)
        XCTAssertFalse(state.hasNonEmptyTranscriptText)
    }

    func testSegmentEditAfterFullTextEditUsesRebuiltBoundaries() throws {
        var state = DocumentState()
        let transcript = synchronized(
            makeTranscript(segmentTexts: ["Hello", "world"]),
            to: "Hello world"
        )
        _ = DocumentReducer.reduce(
            &state,
            event: .completeTranscription(transcript)
        )
        _ = DocumentReducer.reduce(&state, event: .updateTranscriptText("Hello\nworld"))
        let secondID = try XCTUnwrap(state.currentTranscript?.segments[1].id)

        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: secondID, text: "Swift"))
        _ = DocumentReducer.reduce(&state, event: .updateTranscriptText("Hello\nSwift"))

        XCTAssertEqual(state.currentTranscript?.fullText, "Hello\nSwift")
        XCTAssertEqual(state.currentTranscript?.segments.map(\.text), ["Hello", "Swift"])
        XCTAssertEqual(state.transcriptText, "Hello\nSwift")
    }

    func testWhitespaceOnlyTranscriptIsNotExportableContent() {
        var state = DocumentState()

        _ = DocumentReducer.reduce(&state, event: .updateTranscriptText("  \n\t"))

        XCTAssertEqual(state.transcriptText, "  \n\t")
        XCTAssertFalse(state.hasNonEmptyTranscriptText)
    }

    func testUpdateFullTextCommitsActiveSegmentDraftEvenWhenVisibleTextIsUnchanged() throws {
        var state = DocumentState()
        let transcript = makeTranscript(segmentTexts: ["first", "second"])
        _ = DocumentReducer.reduce(&state, event: .completeTranscription(transcript))
        let firstID = try XCTUnwrap(state.currentTranscript?.segments[0].id)
        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: firstID, text: "first edit"))

        _ = DocumentReducer.reduce(&state, event: .updateTranscriptText("first edit\nsecond"))

        XCTAssertNil(state.activeSegmentDraftID)
        XCTAssertEqual(state.transcriptText, "first edit\nsecond")
        XCTAssertEqual(state.currentTranscript?.segments.map(\.text), ["first edit", "second"])
        XCTAssertEqual(state.currentTranscript?.fullText, "first edit\nsecond")
    }

    func testSegmentEditsUpdateNonEmptyContentFlagAcrossPrefixAndSuffix() throws {
        var state = DocumentState()
        let transcript = makeTranscript(segmentTexts: ["first", "second"])
        _ = DocumentReducer.reduce(&state, event: .completeTranscription(transcript))
        let firstID = try XCTUnwrap(state.currentTranscript?.segments[0].id)
        let secondID = try XCTUnwrap(state.currentTranscript?.segments[1].id)

        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: firstID, text: ""))
        XCTAssertTrue(state.hasNonEmptyTranscriptText)

        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: secondID, text: "  "))

        XCTAssertFalse(state.hasNonEmptyTranscriptText)
        XCTAssertEqual(state.transcriptText, "\n  ")
    }

    func testFullTextEditDoesNotUpdateBaseline() {
        var state = DocumentState()
        let transcript = makeTranscript(segmentTexts: ["first", "second"])
        _ = DocumentReducer.reduce(&state, event: .completeTranscription(transcript))

        _ = DocumentReducer.reduce(&state, event: .updateTranscriptText("first edited\nsecond"))

        XCTAssertEqual(state.baselineTranscriptText, "first\nsecond")
    }

    func testCommitExportUpdatesBaselineAndClearsActiveDraft() throws {
        var state = DocumentState()
        let transcript = makeTranscript(segmentTexts: ["first", "second"])
        _ = DocumentReducer.reduce(&state, event: .completeTranscription(transcript))
        let firstID = try XCTUnwrap(state.currentTranscript?.segments[0].id)
        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: firstID, text: "first edit"))
        let exportedTranscript = try XCTUnwrap(state.currentTranscript)

        _ = DocumentReducer.reduce(&state, event: .commitExport(exportedTranscript))

        XCTAssertEqual(state.baselineTranscriptText, "first edit\nsecond")
        XCTAssertNil(state.activeSegmentDraftID)
        XCTAssertEqual(state.transcriptText, "first edit\nsecond")
        XCTAssertTrue(state.hasNonEmptyTranscriptText)
    }

    func testCommitExportSynchronizesStoredTextWithExportedTranscript() throws {
        var state = DocumentState()
        let transcript = makeTranscript(segmentTexts: ["first", "second"])
        _ = DocumentReducer.reduce(&state, event: .completeTranscription(transcript))
        _ = DocumentReducer.reduce(&state, event: .updateTranscriptText("first edited\nsecond"))
        var exportedTranscript = try XCTUnwrap(state.currentTranscript)
        exportedTranscript.applyFullTextEdit("exported\nsecond")

        _ = DocumentReducer.reduce(&state, event: .commitExport(exportedTranscript))

        XCTAssertEqual(state.transcriptText, "exported\nsecond")
        XCTAssertEqual(state.baselineTranscriptText, "exported\nsecond")
    }

    func testRestoreSetsBaselineEditingModeAndCleanSegmentState() {
        var blankState = DocumentState()
        let blankTranscript = makeTranscript(segmentTexts: ["  "])

        _ = DocumentReducer.reduce(&blankState, event: .restore(blankTranscript))

        XCTAssertEqual(blankState.baselineTranscriptText, blankTranscript.fullText)
        XCTAssertTrue(blankState.isEditingTranscript)
        XCTAssertFalse(blankState.hasSegmentTextEdits)
        XCTAssertFalse(blankState.hasNonEmptyTranscriptText)

        var playableState = DocumentState()
        let playableTranscript = makeTranscript(segmentTexts: ["text"])

        _ = DocumentReducer.reduce(&playableState, event: .restore(playableTranscript))

        XCTAssertFalse(playableState.isEditingTranscript)
        XCTAssertTrue(playableState.hasNonEmptyTranscriptText)
    }

    func testRestoreDiscardsActiveSegmentDraftAndUsesRestoredTranscript() throws {
        var state = DocumentState()
        let original = makeTranscript(segmentTexts: ["original first", "original second"])
        _ = DocumentReducer.reduce(&state, event: .completeTranscription(original))
        let draftID = try XCTUnwrap(state.currentTranscript?.segments[0].id)
        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: draftID, text: "draft edit"))
        XCTAssertNotNil(state.activeSegmentDraftID)

        let restored = makeTranscript(segmentTexts: ["restored first", "restored second"])
        _ = DocumentReducer.reduce(&state, event: .restore(restored))

        XCTAssertNil(state.activeSegmentDraftID)
        XCTAssertNil(state.activeSegmentDraftText)
        XCTAssertEqual(state.transcriptText, restored.fullText)
        XCTAssertEqual(state.baselineTranscriptText, restored.fullText)
        XCTAssertEqual(state.currentTranscript?.id, restored.id)
        XCTAssertEqual(state.currentTranscript?.fullText, restored.fullText)
        XCTAssertEqual(state.currentTranscript?.segments.map(\.text), restored.segments.map(\.text))
    }

    func testJapaneseSegmentEditsKeepUTF8BoundariesAfterCommit() throws {
        var state = DocumentState()
        let transcript = makeTranscript(segmentTexts: ["あいう", "えお"])
        _ = DocumentReducer.reduce(&state, event: .completeTranscription(transcript))
        let firstID = try XCTUnwrap(state.currentTranscript?.segments[0].id)
        let secondID = try XCTUnwrap(state.currentTranscript?.segments[1].id)

        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: secondID, text: "えお編集"))
        XCTAssertEqual(state.transcriptText, "あいう\nえお編集")

        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: firstID, text: "あ"))

        XCTAssertEqual(state.transcriptText, "あ\nえお編集")
        XCTAssertEqual(state.currentTranscript?.segments.map(\.text), ["あ", "えお編集"])
        XCTAssertEqual(state.currentTranscript?.fullText, "あ\nえお編集")
    }

    private func synchronized(_ transcript: Transcript, to text: String) -> Transcript {
        var transcript = transcript
        transcript.applyFullTextEdit(text)
        return transcript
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
