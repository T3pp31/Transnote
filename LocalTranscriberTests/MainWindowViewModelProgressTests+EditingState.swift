import XCTest

@testable import LocalTranscriber

extension MainWindowViewModelProgressTests {
    func testCanCopyTranscriptRequiresNonEmptyResult() {
        viewModel = makeIsolatedViewModel()
        XCTAssertFalse(viewModel.canCopyTranscript)

        viewModel.restoreTranscript(Transcript(sourceFileName: "a.wav", fullText: "text"))
        XCTAssertTrue(viewModel.canCopyTranscript)
    }

    func testCanExportTracksTranscriptTextUpdatesIncludingWhitespaceOnly() {
        viewModel = makeIsolatedViewModel()
        viewModel.restoreTranscript(Transcript(sourceFileName: "a.wav", fullText: ""))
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

    func testTranscriptTextSetterKeepsHeldTranscriptInSync() {
        viewModel = makeIsolatedViewModel()
        let segments = [
            TranscriptSegment(startTime: 0, endTime: 1, text: "前半"),
            TranscriptSegment(startTime: 1, endTime: 2, text: "後半"),
        ]
        viewModel.restoreTranscript(Transcript(sourceFileName: "a.wav", fullText: "前半\n後半", segments: segments))

        // TextEditor の Binding 経由の書き込みでも、表示テキストだけが Transcript からずれない。
        viewModel.transcriptText = "前半\n編集後"

        XCTAssertEqual(viewModel.transcriptText, "前半\n編集後")
        XCTAssertEqual(viewModel.currentTranscript?.fullText, "前半\n編集後")
        XCTAssertEqual(viewModel.currentTranscript?.segments.map(\.text), ["前半", "編集後"])
        XCTAssertEqual(viewModel.currentTranscript?.segments.map(\.id), segments.map(\.id))
        XCTAssertEqual(viewModel.baselineTranscriptText, "前半\n後半")
        XCTAssertTrue(viewModel.hasUnsavedChanges)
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

    func testTemporaryTranscriptForRecoveryLoadsOffMainThread() async {
        let transcript = Transcript(sourceFileName: "recovery.wav", fullText: "復旧本文")
        let store = ThreadRecordingHistoryStore(transcript: transcript)
        viewModel = makeTestMainWindowViewModel(
            fileAccess: SecurityScopedFileAccess(),
            settings: AppSettings(),
            historyStore: store
        )

        let recovered = await viewModel.temporaryTranscriptForRecovery()

        XCTAssertEqual(recovered?.id, transcript.id)
        XCTAssertEqual(store.loadWasMainThread, false)
    }

    func testRestoreTranscriptAndClearTemporaryRecoveryStopsPlaybackAndClearsTemporaryRecovery() throws {
        viewModel = makeIsolatedViewModel()
        try isolatedHistoryStore.saveTemporary(Transcript(sourceFileName: "old.wav", fullText: "古い復旧データ"))
        viewModel.playingSegmentID = UUID()
        viewModel.isSegmentPaused = true

        viewModel.restoreTranscriptAndClearTemporary(
            Transcript(sourceFileName: "restored.wav", fullText: "復元した本文")
        )

        XCTAssertNil(viewModel.playingSegmentID)
        XCTAssertFalse(viewModel.isSegmentPaused)
        XCTAssertNil(isolatedHistoryStore.loadTemporary())
        XCTAssertEqual(viewModel.transcriptText, "復元した本文")
    }

    func testRestoreTranscriptAndClearTemporaryRecoveryDoesNothingWhileBusy() throws {
        viewModel = makeIsolatedViewModel()
        try isolatedHistoryStore.saveTemporary(Transcript(sourceFileName: "old.wav", fullText: "古い復旧データ"))
        XCTAssertEqual(
            viewModel.applyWorkflowEvent(.start(kind: .transcription, id: UUID())),
            .started
        )

        viewModel.restoreTranscriptAndClearTemporary(
            Transcript(sourceFileName: "restored.wav", fullText: "復元した本文")
        )

        XCTAssertNil(viewModel.currentTranscript)
        XCTAssertEqual(viewModel.transcriptText, "")
        XCTAssertEqual(viewModel.uiState, .idle)
        XCTAssertTrue(viewModel.isBusy)
        XCTAssertNotNil(isolatedHistoryStore.loadTemporary())
    }

    func testRestoreTranscriptClearsSelectedFileWhenSourceFileDoesNotMatch() {
        viewModel = makeIsolatedViewModel()
        viewModel.selectedFile = AudioFileInfo(
            url: audioURL,
            fileName: "current.wav",
            fileExtension: "wav",
            fileSizeBytes: 64
        )

        viewModel.restoreTranscript(Transcript(sourceFileName: "other.wav", fullText: "復元した本文"))

        XCTAssertNil(viewModel.selectedFile)
    }

    func testRestoreTranscriptKeepsSelectedFileWhenSourceFileMatches() {
        viewModel = makeIsolatedViewModel()
        viewModel.selectedFile = AudioFileInfo(
            url: audioURL,
            fileName: "same.wav",
            fileExtension: "wav",
            fileSizeBytes: 64
        )

        viewModel.restoreTranscript(Transcript(sourceFileName: "same.wav", fullText: "復元した本文"))

        XCTAssertEqual(viewModel.selectedFile?.fileName, "same.wav")
    }
}

private final class ThreadRecordingHistoryStore: TranscriptHistoryStoring, @unchecked Sendable {
    private let lock = NSLock()
    private let transcript: Transcript?
    private var recordedLoadWasMainThread: Bool?

    init(transcript: Transcript?) {
        self.transcript = transcript
    }

    var loadWasMainThread: Bool? {
        lock.lock()
        defer { lock.unlock() }
        return recordedLoadWasMainThread
    }

    func saveWithTemporary(_: Transcript) throws {}

    func loadTemporary() -> Transcript? {
        lock.lock()
        recordedLoadWasMainThread = Thread.isMainThread
        lock.unlock()
        return transcript
    }

    func clearTemporary() {}
}
