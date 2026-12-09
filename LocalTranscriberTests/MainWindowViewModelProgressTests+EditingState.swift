import XCTest

@testable import LocalTranscriber

extension MainWindowViewModelProgressTests {
    func testCanCopyTranscriptRequiresNonEmptyResult() {
        viewModel = makeIsolatedViewModel()
        XCTAssertFalse(viewModel.canCopyTranscript)

        viewModel.currentTranscript = Transcript(sourceFileName: "a.wav", fullText: "text")
        viewModel.transcriptText = "text"
        XCTAssertTrue(viewModel.canCopyTranscript)
    }

    func testCanExportTracksTranscriptTextUpdatesIncludingWhitespaceOnly() {
        viewModel = makeIsolatedViewModel()
        viewModel.currentTranscript = Transcript(sourceFileName: "a.wav", fullText: "text")
        XCTAssertFalse(viewModel.canExport)

        viewModel.transcriptText = "text"
        XCTAssertTrue(viewModel.canExport)

        viewModel.transcriptText = "   \n\t "
        XCTAssertFalse(viewModel.canExport)

        viewModel.transcriptText = "  text  "
        XCTAssertTrue(viewModel.canExport)

        viewModel.transcriptText = ""
        XCTAssertFalse(viewModel.canExport)
    }

    func testHasPlayableSegmentsReturnsFalseForEmptySegments() {
        let transcript = Transcript(sourceFileName: "test.wav", fullText: "hello", segments: [])

        XCTAssertFalse(MainWindowViewModel.hasPlayableSegments(in: transcript))
    }

    func testHasPlayableSegmentsReturnsTrueWhenSegmentTextExists() {
        let transcript = Transcript(
            sourceFileName: "test.wav",
            fullText: "hello",
            segments: [TranscriptSegment(startTime: 0, endTime: 1, text: "hello")]
        )

        XCTAssertTrue(MainWindowViewModel.hasPlayableSegments(in: transcript))
    }

    func testDisplayModePickerVisibleWhenEditableWithPlayableSegments() {
        XCTAssertTrue(
            TranscriptEditorView.shouldShowDisplayModePicker(isEditable: true, hasPlayableSegments: true),
            "全文を削除して text が空でも、セグメント表示へ戻る Picker を表示し続ける"
        )
    }

    func testDisplayModePickerHiddenWhenNotEditableOrWithoutPlayableSegments() {
        XCTAssertFalse(TranscriptEditorView.shouldShowDisplayModePicker(isEditable: false, hasPlayableSegments: true))
        XCTAssertFalse(TranscriptEditorView.shouldShowDisplayModePicker(isEditable: true, hasPlayableSegments: false))
        XCTAssertFalse(TranscriptEditorView.shouldShowDisplayModePicker(isEditable: false, hasPlayableSegments: false))
    }

    func testTextEditorSelectionWaitsForEmptySegmentsToSettle() {
        let segment = TranscriptSegment(startTime: 0, endTime: 1, text: "text")

        XCTAssertFalse(TranscriptEditorView.shouldUseTextEditorForSettledTranscript(isEditable: true, segments: nil))
        XCTAssertTrue(TranscriptEditorView.shouldUseTextEditorForSettledTranscript(isEditable: true, segments: []))
        XCTAssertFalse(
            TranscriptEditorView.shouldUseTextEditorForSettledTranscript(isEditable: true, segments: [segment]))
        XCTAssertFalse(TranscriptEditorView.shouldUseTextEditorForSettledTranscript(isEditable: false, segments: []))
    }

    func testCopyTranscriptCopiesCurrentEditedTextThroughSystemActions() {
        let systemActions = SpySystemActions()
        viewModel = makeTestMainWindowViewModel(
            fileAccess: SecurityScopedFileAccess(),
            settings: AppSettings(),
            systemActions: systemActions
        )
        viewModel.restoreTranscript(Transcript(sourceFileName: "copy.wav", fullText: "元の本文"))
        viewModel.updateTranscriptText("編集後の本文")

        viewModel.copyTranscript()

        XCTAssertEqual(systemActions.copiedTexts, ["編集後の本文"])
        XCTAssertNotNil(viewModel.toast)
    }
}
