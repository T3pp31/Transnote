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

        _ = DocumentReducer.reduce(&state, event: .updateFullText("first edited\nsecond"))

        XCTAssertEqual(state.transcriptText, "first edited\nsecond")
        XCTAssertEqual(state.currentTranscript?.fullText, "first edited\nsecond")
        XCTAssertEqual(state.currentTranscript?.segments.map(\.text), ["first edited", "second"])
    }

    func testSegmentDraftEditsFullTextWithoutCopyingTranscriptUntilCommit() throws {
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

        _ = DocumentReducer.reduce(&state, event: .updateFullText("first edit\nreplacement"))

        XCTAssertNil(state.activeSegmentDraftID)
        XCTAssertEqual(state.transcriptText, "first edit\nreplacement")
        XCTAssertEqual(state.currentTranscript?.segments.map(\.text), ["first edit", "replacement"])
        XCTAssertEqual(state.currentTranscript?.fullText, state.transcriptText)
    }

    func testPartialTranscriptTextIsIgnoredWhileTranscriptIsHeld() throws {
        var state = DocumentState()
        let transcript = makeTranscript(segmentTexts: ["first", "second"])
        _ = DocumentReducer.reduce(&state, event: .completeTranscription(transcript))
        let segmentID = try XCTUnwrap(state.currentTranscript?.segments[0].id)
        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: segmentID, text: "first edit"))

        let effect = DocumentReducer.reduce(&state, event: .setPartialTranscriptText("partial"))

        XCTAssertEqual(effect, .unchanged, "Transcript 保持中は部分結果で表示テキストだけを置き換えない")
        XCTAssertEqual(state.activeSegmentDraftID, segmentID)
        XCTAssertEqual(state.transcriptText, "first edit\nsecond")
        XCTAssertEqual(state.currentTranscript?.fullText, state.transcriptText)
        XCTAssertEqual(state.baselineTranscriptText, "first\nsecond")
    }

    func testPartialTranscriptTextIsReplacedByCompletedTranscriptFullText() {
        var state = DocumentState()
        _ = DocumentReducer.reduce(&state, event: .prepareTranscription)
        XCTAssertEqual(DocumentReducer.reduce(&state, event: .setPartialTranscriptText("partial")), .changed)
        XCTAssertEqual(state.transcriptText, "partial")
        XCTAssertNil(state.currentTranscript)

        let transcript = makeTranscript(segmentTexts: ["final", "text"])
        _ = DocumentReducer.reduce(&state, event: .completeTranscription(transcript))

        XCTAssertEqual(state.transcriptText, transcript.fullText)
        XCTAssertEqual(state.baselineTranscriptText, transcript.fullText)
        XCTAssertEqual(state.currentTranscript?.fullText, transcript.fullText)
        XCTAssertTrue(state.hasNonEmptyTranscriptText)
    }

    func testUpdateFullTextWithAlreadySynchronizedTextIsUnchanged() {
        var state = DocumentState()
        let transcript = synchronized(
            makeTranscript(segmentTexts: ["a", "a b c d e f g h"]),
            to: "a b c d e f g h"
        )
        _ = DocumentReducer.reduce(&state, event: .completeTranscription(transcript))

        let effect = DocumentReducer.reduce(&state, event: .updateFullText("a b c d e f g h"))

        XCTAssertEqual(effect, .unchanged, "Binding と onChange が同じ全文を続けて送っても再同期しない")
        XCTAssertEqual(state.currentTranscript?.segments.map(\.text), transcript.segments.map(\.text))
        XCTAssertEqual(state.transcriptText, "a b c d e f g h")
    }

    func testIsTranscriptTextEmptyMatchesEffectiveTextAcrossSources() throws {
        var state = DocumentState()
        XCTAssertTrue(state.isTranscriptTextEmpty)

        _ = DocumentReducer.reduce(&state, event: .setPartialTranscriptText("partial"))
        XCTAssertFalse(state.isTranscriptTextEmpty)

        _ = DocumentReducer.reduce(&state, event: .restore(makeTranscript(segmentTexts: [""])))
        XCTAssertTrue(state.isTranscriptTextEmpty)

        let transcript = makeTranscript(segmentTexts: ["first", "second"])
        _ = DocumentReducer.reduce(&state, event: .restore(transcript))
        XCTAssertFalse(state.isTranscriptTextEmpty)

        let firstID = try XCTUnwrap(state.currentTranscript?.segments[0].id)
        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: firstID, text: ""))
        XCTAssertEqual(state.transcriptText, "\nsecond")
        XCTAssertFalse(state.isTranscriptTextEmpty, "ドラフトの前後に本文が残る間は空ではない")

        _ = DocumentReducer.reduce(&state, event: .updateFullText(""))
        XCTAssertTrue(state.isTranscriptTextEmpty)

        let single = makeTranscript(segmentTexts: ["only"])
        _ = DocumentReducer.reduce(&state, event: .restore(single))
        let singleID = try XCTUnwrap(state.currentTranscript?.segments[0].id)
        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: singleID, text: ""))
        XCTAssertNotNil(state.activeSegmentDraftID)
        XCTAssertEqual(state.transcriptText, "")
        XCTAssertTrue(state.isTranscriptTextEmpty, "ドラフト本文と前後が空なら全文を組み立てずに空と判定する")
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
            event: .completeTranscription(synchronized(transcript, to: "sanitized text"))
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
            event: .completeTranscription(synchronized(transcript, to: "Hello world today"))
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
        XCTAssertEqual(state.currentTranscript?.segments.map(\.text), ["", ""])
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
        _ = DocumentReducer.reduce(&state, event: .updateFullText("Hello\nworld"))
        let secondID = try XCTUnwrap(state.currentTranscript?.segments[1].id)

        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: secondID, text: "Swift"))
        _ = DocumentReducer.reduce(&state, event: .updateFullText("Hello\nSwift"))

        XCTAssertEqual(state.currentTranscript?.fullText, "Hello\nSwift")
        XCTAssertEqual(state.currentTranscript?.segments.map(\.text), ["Hello", "Swift"])
        XCTAssertEqual(state.transcriptText, "Hello\nSwift")
    }

    func testWhitespaceOnlyTranscriptIsNotExportableContent() {
        var state = DocumentState()

        _ = DocumentReducer.reduce(&state, event: .setPartialTranscriptText("  \n\t"))

        XCTAssertEqual(state.transcriptText, "  \n\t")
        XCTAssertFalse(state.hasNonEmptyTranscriptText)
    }

    func testUpdateFullTextCommitsActiveSegmentDraftEvenWhenVisibleTextIsUnchanged() throws {
        var state = DocumentState()
        let transcript = makeTranscript(segmentTexts: ["first", "second"])
        _ = DocumentReducer.reduce(&state, event: .completeTranscription(transcript))
        let firstID = try XCTUnwrap(state.currentTranscript?.segments[0].id)
        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: firstID, text: "first edit"))

        _ = DocumentReducer.reduce(&state, event: .updateFullText("first edit\nsecond"))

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

        _ = DocumentReducer.reduce(&state, event: .updateFullText("first edited\nsecond"))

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
        _ = DocumentReducer.reduce(&state, event: .updateFullText("first edited\nsecond"))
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

    func testRestoreDiscardsActiveSegmentDraftAndLoadsRestoredTranscript() throws {
        // 復元先のセグメント数がドラフトの index 以下（範囲外になる）場合と、より多い（別セグメントへ混入する）場合の両方を検証する。
        for restoredTexts in [["restored"], ["restored one", "restored two", "restored three"]] {
            var state = DocumentState()
            _ = DocumentReducer.reduce(
                &state, event: .completeTranscription(makeTranscript(segmentTexts: ["first", "second"])))
            let draftID = try XCTUnwrap(state.currentTranscript?.segments[1].id)
            _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: draftID, text: "second edit"))
            XCTAssertEqual(state.activeSegmentDraftID, draftID)

            let restored = makeTranscript(segmentTexts: restoredTexts)
            _ = DocumentReducer.reduce(&state, event: .restore(restored))

            XCTAssertNil(state.activeSegmentDraftID)
            XCTAssertNil(state.activeSegmentDraftText)
            XCTAssertFalse(state.hasSegmentTextEdits)
            XCTAssertEqual(state.transcriptText, restored.fullText)
            XCTAssertEqual(state.baselineTranscriptText, restored.fullText)
            XCTAssertEqual(state.currentTranscript?.id, restored.id)
            XCTAssertEqual(state.currentTranscript?.fullText, restored.fullText)
            XCTAssertEqual(state.currentTranscript?.segments.map(\.id), restored.segments.map(\.id))
            XCTAssertEqual(state.currentTranscript?.segments.map(\.text), restored.segments.map(\.text))
        }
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

    func testRedeliveredSegmentTextIsUnchanged() throws {
        var state = DocumentState()
        let transcript = makeTranscript(segmentTexts: ["first", "second"])
        _ = DocumentReducer.reduce(&state, event: .completeTranscription(transcript))
        let firstID = try XCTUnwrap(state.currentTranscript?.segments[0].id)

        XCTAssertEqual(
            DocumentReducer.reduce(&state, event: .updateSegmentText(id: firstID, text: "first edit")),
            .changed
        )
        XCTAssertEqual(
            DocumentReducer.reduce(&state, event: .updateSegmentText(id: firstID, text: "first edit")),
            .unchanged
        )
    }

    func testCommittedSegmentDraftDoesNotReapplyOrNormalizeUnchangedFullText() throws {
        var state = DocumentState()
        var transcript = makeTranscript(segmentTexts: ["first", "second"])
        transcript.fullText = "first\r\nsecond"
        _ = DocumentReducer.reduce(&state, event: .completeTranscription(transcript))
        let firstID = try XCTUnwrap(state.currentTranscript?.segments[0].id)
        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: firstID, text: "first edit"))
        let committedText = state.transcriptText

        XCTAssertEqual(
            DocumentReducer.reduce(&state, event: .updateFullText(committedText)),
            .changed
        )
        XCTAssertEqual(state.currentTranscript?.fullText, committedText)
        XCTAssertEqual(state.transcriptText, committedText)
        XCTAssertTrue(committedText.contains("\r\n"))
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
