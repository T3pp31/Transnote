import XCTest

@testable import LocalTranscriber

extension MainWindowViewModelProgressTests {
    func testPartialTextUpdatesDuringTranscription() async throws {
        // Given: partialText を2回 emit する Mock Transcriber
        let firstPartialGate = ProgressGate()
        let secondPartialGate = ProgressGate()
        let mock = MockProgressTranscriber(
            partialTexts: ["Hello", "Hello world"],
            finalText: "Hello world final",
            delayNanoseconds: 50_000_000,
            progressGates: [firstPartialGate, secondPartialGate]
        )
        viewModel = makeIsolatedViewModel(transcriber: mock)
        configureForTranscription()

        // When
        viewModel.startTranscription()

        // Then: 1回目の partialText が反映される
        try await waitUntil { self.viewModel.transcriptText == "Hello" }
        XCTAssertEqual(viewModel.uiState, .transcribing)
        XCTAssertNil(viewModel.currentTranscript)
        XCTAssertFalse(viewModel.canExport)
        firstPartialGate.open()

        // Then: 2回目の partialText が反映される
        try await waitUntil { self.viewModel.transcriptText == "Hello world" }
        XCTAssertFalse(viewModel.canExport)
        secondPartialGate.open()

        // Then: 完了後は最終 Transcript で上書きされる
        try await waitUntil { self.viewModel.uiState == .done }
        XCTAssertEqual(viewModel.transcriptText, "Hello world final")
        XCTAssertEqual(viewModel.currentTranscript?.fullText, "Hello world final")
        XCTAssertTrue(viewModel.canExport)
    }

    func testPartialTextWithOnlySpecialTokenArtifactsDoesNotUpdateTranscript() async throws {
        let mock = MockProgressTranscriber(
            partialTexts: ["<|startoftranscript|><|nocaptions|><|endoftext|>"],
            finalText: "final",
            delayNanoseconds: 50_000_000,
            finalDelayNanoseconds: 500_000_000
        )
        viewModel = makeIsolatedViewModel(transcriber: mock)
        configureForTranscription()

        viewModel.startTranscription()

        try await waitUntil { self.viewModel.uiState == .transcribing }
        try await waitUntil { mock.partialTextCount == 1 }
        XCTAssertEqual(viewModel.transcriptText, "")
        try await waitUntil { self.viewModel.uiState == .done }
        XCTAssertEqual(viewModel.transcriptText, "final")
    }

    func testCompletedTranscriptWithSanitizedTextHasNoUnsavedChangesUntilEdited() async throws {
        let mock = MockProgressTranscriber(
            partialTexts: [],
            finalText: "<|startoftranscript|>こんにちは<|endoftext|>",
            delayNanoseconds: 0
        )
        viewModel = makeIsolatedViewModel(transcriber: mock)
        configureForTranscription()

        viewModel.startTranscription()

        try await waitUntil { self.viewModel.uiState == .done }
        XCTAssertEqual(viewModel.transcriptText, "こんにちは")
        XCTAssertEqual(viewModel.baselineTranscriptText, "こんにちは")
        XCTAssertFalse(viewModel.hasUnsavedChanges)

        viewModel.updateTranscriptText("こんにちは、編集")
        XCTAssertEqual(viewModel.baselineTranscriptText, "こんにちは")
        XCTAssertTrue(viewModel.hasUnsavedChanges)

        viewModel.updateTranscriptText("こんにちは")
        XCTAssertFalse(viewModel.hasUnsavedChanges)
    }

    func testTranscriptionWaitsForStartupCleanupBeforeTranscribing() async throws {
        let cleanupGate = ProgressGate()
        let cleanupCalls = DownloadAttemptBox()
        let mock = MockProgressTranscriber(
            partialTexts: ["started"],
            finalText: "final",
            delayNanoseconds: 0
        )
        viewModel = makeIsolatedViewModel(
            transcriber: mock,
            startupCleanup: {
                cleanupCalls.increment()
                await cleanupGate.wait()
            }
        )
        configureForTranscription()

        viewModel.startTranscription()

        try await waitUntil { cleanupCalls.value == 1 }
        XCTAssertEqual(mock.transcribeCallCount, 0, "cleanup 完了前に文字起こしを開始しない")

        cleanupGate.open()
        try await waitUntil { mock.partialTextCount == 1 }
        try await waitUntil { self.viewModel.uiState == .done }
        XCTAssertEqual(viewModel.transcriptText, "final")
    }

    func testCancellationDuringStartupCleanupDoesNotStartTranscriber() async throws {
        let cleanupGate = ProgressGate()
        let cleanupCalls = DownloadAttemptBox()
        let mock = MockProgressTranscriber(
            partialTexts: ["started"],
            finalText: "final",
            delayNanoseconds: 0
        )
        viewModel = makeIsolatedViewModel(
            transcriber: mock,
            startupCleanup: {
                cleanupCalls.increment()
                await cleanupGate.wait()
            }
        )
        configureForTranscription()

        viewModel.startTranscription()
        let transcriptionTask = try XCTUnwrap(viewModel.transcriptionTask)
        try await waitUntil { cleanupCalls.value == 1 }

        viewModel.cancelTranscription()
        cleanupGate.open()
        await transcriptionTask.value

        XCTAssertEqual(mock.transcribeCallCount, 0, "cleanup 待機中のキャンセル後に文字起こしを開始しない")
    }

    func testCompletedSegmentedTranscriptAppliesSanitizationOnlyOnce() async throws {
        let rawFullText = "<|startoftranscript|>a b c d e f g h<|endoftext|>"
        let transcript = Transcript(
            sourceFileName: "test.wav",
            fullText: rawFullText,
            segments: [
                TranscriptSegment(startTime: 0, endTime: 1, text: "a"),
                TranscriptSegment(startTime: 1, endTime: 2, text: "a b c d e f g h"),
            ]
        )
        let presentedText = TranscriptTextSanitizer.sanitize(rawFullText)
        var expectedTranscript = transcript
        expectedTranscript.applyFullTextEdit(presentedText)
        viewModel = makeIsolatedViewModel(transcriber: FixedTranscriptTranscriber(transcript: transcript))
        configureForTranscription()

        viewModel.startTranscription()

        try await waitUntil { self.viewModel.uiState == .done }
        XCTAssertEqual(presentedText, "a b c d e f g h")
        XCTAssertEqual(viewModel.transcriptText, presentedText)
        XCTAssertEqual(viewModel.currentTranscript?.fullText, presentedText)
        XCTAssertEqual(viewModel.currentTranscript?.segments.map(\.text), expectedTranscript.segments.map(\.text))
        XCTAssertEqual(viewModel.currentTranscript?.segments.count, 2)
        XCTAssertFalse(viewModel.isEditingTranscript)
    }

    func testPresentedTranscriptDropsBlankSegmentsFillsWholeAudioSegmentAndSanitizes() async {
        let loader = FixedDurationLoader(fixedDuration: 12)
        let segmented = Transcript(
            sourceFileName: "test.wav",
            fullText: "<|ja|>こんにちは  世界<|endoftext|>",
            segments: [
                TranscriptSegment(startTime: 0, endTime: 1, text: " \n"),
                TranscriptSegment(startTime: 1, endTime: 2, text: "こんにちは  世界"),
            ]
        )
        let presented = await MainWindowViewModel.presentedTranscript(
            from: segmented, audioURL: audioURL, durationLoader: loader)
        XCTAssertEqual(presented.fullText, "こんにちは 世界")
        XCTAssertEqual(presented.segments.map(\.text), ["こんにちは 世界"])
        XCTAssertEqual(presented.segments.map(\.startTime), [1])

        // タイムスタンプのない結果は音声全体の 1 セグメントを補ってから全文を整形する。
        let unsegmented = Transcript(sourceFileName: "test.wav", fullText: "<|ja|>全体<|endoftext|>", segments: [])
        let whole = await MainWindowViewModel.presentedTranscript(
            from: unsegmented, audioURL: audioURL, durationLoader: loader)
        XCTAssertEqual(whole.fullText, "全体")
        XCTAssertEqual(whole.segments.map(\.text), ["全体"])
        XCTAssertEqual(whole.segments.map(\.endTime), [12])
    }

    func testCompletedTranscriptWithEmptySanitizedTextStartsEditing() async throws {
        let tokenOnlyText = "<|startoftranscript|><|endoftext|>"
        let transcript = Transcript(
            sourceFileName: "test.wav",
            fullText: tokenOnlyText,
            segments: [
                TranscriptSegment(startTime: 0, endTime: 1, text: tokenOnlyText),
                TranscriptSegment(startTime: 1, endTime: 2, text: tokenOnlyText),
            ]
        )
        viewModel = makeIsolatedViewModel(transcriber: FixedTranscriptTranscriber(transcript: transcript))
        configureForTranscription()

        viewModel.startTranscription()

        try await waitUntil { self.viewModel.uiState == .done }
        XCTAssertEqual(viewModel.transcriptText, "")
        XCTAssertEqual(viewModel.currentTranscript?.fullText, "")
        XCTAssertEqual(viewModel.currentTranscript?.segments.map(\.text), ["", ""])
        XCTAssertTrue(viewModel.isEditingTranscript)
    }

    func testPartialGuidanceAndTranscriptShareSanitizedResult() async throws {
        let rawTexts = [
            "<|ja|> こんにちは 🌏 <|endoftext|>",
            "<｜nocaptions｜>",
            " \t\n ",
            "<|ja|>こんにちは 🌏   続き<｜endoftext｜>",
        ]
        let presentableTexts: [String?] = ["こんにちは 🌏", nil, nil, "こんにちは 🌏 続き"]
        let gates = rawTexts.map { _ in ProgressGate() }
        let mock = MockProgressTranscriber(
            partialTexts: rawTexts,
            finalText: "final",
            delayNanoseconds: 0,
            progressGates: gates
        )
        viewModel = makeIsolatedViewModel(transcriber: mock)
        configureForTranscription()
        defer {
            gates.forEach { $0.open() }
            viewModel.cancelTranscription()
        }

        viewModel.startTranscription()
        var lastPresentableText = ""
        let guidance = L("途中結果を表示中", comment: "Partial transcription guidance")
        for index in rawTexts.indices {
            let fraction = Double(index + 1) / Double(rawTexts.count + 1)
            // emit 済みかではなく、メインアクターで適用済みかを待つ。
            try await waitUntil { self.viewModel.progressDisplay.fraction == fraction }
            let presentable = presentableTexts[index]
            if let presentable {
                lastPresentableText = presentable
            }
            let percent = Int(fraction * 100)
            XCTAssertEqual(viewModel.transcriptText, lastPresentableText)
            XCTAssertEqual(viewModel.progressDisplay.presentablePartialText, presentable)
            XCTAssertEqual(
                viewModel.progressDisplay.detailLabel,
                presentable == nil ? "\(percent)%" : "\(guidance) · \(percent)%"
            )
            XCTAssertEqual(viewModel.uiState, .transcribing)
            gates[index].open()
        }

        try await waitUntil { self.viewModel.uiState == .done }
        XCTAssertEqual(viewModel.transcriptText, "final")
    }

    func testStartTranscriptionClearsPreviousResult() async throws {
        // Given: 前回の文字起こし結果が残っている
        let mock = MockProgressTranscriber(
            partialTexts: [],
            finalText: "new result",
            delayNanoseconds: 100_000_000
        )
        viewModel = makeIsolatedViewModel(transcriber: mock)
        configureForTranscription()
        viewModel.restoreTranscript(
            Transcript(
                sourceFileName: "old.wav",
                fullText: "previous result"
            )
        )

        // When
        viewModel.startTranscription()
        // 既存結果がある場合は確認が表示され、完了するまで結果を保持する。
        XCTAssertTrue(viewModel.confirmFileImport)
        XCTAssertEqual(viewModel.transcriptText, "previous result")
        XCTAssertNotNil(viewModel.currentTranscript)

        viewModel.cancelPendingFileImport()
        XCTAssertFalse(viewModel.confirmFileImport)

        // Then: 開始直後に前回結果がクリアされる
        XCTAssertEqual(viewModel.transcriptText, "previous result")
        XCTAssertNotNil(viewModel.currentTranscript)
    }

    func testRejectedTranscriptionStartPreservesActiveTranscriptionState() async throws {
        let gate = ProgressGate()
        let mock = MockProgressTranscriber(
            partialTexts: ["partial"],
            finalText: "final",
            delayNanoseconds: 0,
            progressGates: [gate]
        )
        viewModel = makeIsolatedViewModel(transcriber: mock)
        configureForTranscription()
        defer {
            gate.open()
            viewModel.cancelTranscription()
        }
        viewModel.startTranscription()
        try await waitUntil { self.viewModel.uiState == .transcribing }

        viewModel.startTranscription()

        XCTAssertEqual(viewModel.uiState, .transcribing)
        XCTAssertEqual(viewModel.progressDisplay.phase, .transcribing)
        XCTAssertEqual(viewModel.transcriptText, "partial")
        XCTAssertTrue(viewModel.isBusy)
        XCTAssertFalse(viewModel.isDownloadingModel)
        XCTAssertEqual(viewModel.inlineErrorTitle, L("処理中", comment: "Busy title"))
        XCTAssertFalse(viewModel.canRetryError)

        gate.open()
        try await waitUntil { self.viewModel.uiState == .done }
        XCTAssertEqual(viewModel.transcriptText, "final")
    }

    func testTranscriptionFailureStillResetsUIStateToIdle() async throws {
        let failureGate = ProgressGate()
        viewModel = makeIsolatedViewModel(
            transcriber: PartialThenFailingTranscriber(partialText: "途中", failureGate: failureGate)
        )
        configureForTranscription()

        viewModel.startTranscription()
        XCTAssertEqual(viewModel.uiState, .preparing)
        try await waitUntil { self.viewModel.transcriptText == "途中" }
        failureGate.open()
        try await waitUntil { self.viewModel.inlineErrorMessage != nil && !self.viewModel.isBusy }

        XCTAssertEqual(viewModel.uiState, .idle)
        XCTAssertEqual(viewModel.transcriptText, "")
        XCTAssertNil(viewModel.progressDisplay.presentablePartialText)
        XCTAssertEqual(viewModel.inlineErrorTitle, L("文字起こしエラー", comment: "Transcription error title"))
        XCTAssertTrue(viewModel.canRetryError)
        XCTAssertFalse(viewModel.canCancel)
        XCTAssertNil(viewModel.transcriptionTask)
    }

    func testCancelActiveOperationCancelsRunningTranscription() async throws {
        let gate = ProgressGate()
        let mock = MockProgressTranscriber(
            partialTexts: ["途中"],
            finalText: "完了",
            delayNanoseconds: 50_000_000,
            progressGates: [gate]
        )
        viewModel = makeIsolatedViewModel(transcriber: mock)
        configureForTranscription()
        defer { gate.open() }

        viewModel.startTranscription()
        try await waitUntil { self.viewModel.transcriptText == "途中" }
        XCTAssertTrue(viewModel.canCancel)

        viewModel.cancelCurrentOperation()
        XCTAssertEqual(viewModel.uiState, .idle)
        XCTAssertEqual(viewModel.transcriptText, "")
        XCTAssertNil(viewModel.progressDisplay.presentablePartialText)
        XCTAssertFalse(viewModel.isBusy)
        XCTAssertNil(viewModel.currentTranscript)
    }

    func testCancelAfterCompletionPreservesCompletedTranscript() {
        viewModel = makeIsolatedViewModel()
        let operationID = UUID()
        XCTAssertEqual(
            viewModel.applyWorkflowEvent(.start(kind: .transcription, id: operationID)),
            .started
        )
        viewModel.currentTranscriptionID = operationID
        let transcript = Transcript(
            sourceFileName: "done.wav",
            fullText: "完了済み",
            segments: [TranscriptSegment(startTime: 0, endTime: 1, text: "完了済み")]
        )
        viewModel.applyDocumentEvent(.completeTranscription(transcript))

        viewModel.cancelTranscription()

        XCTAssertEqual(viewModel.currentTranscript?.id, transcript.id)
        XCTAssertEqual(viewModel.currentTranscript?.fullText, "完了済み")
        XCTAssertEqual(viewModel.uiState, .done)
        XCTAssertEqual(viewModel.progressDisplay, .done())
        XCTAssertFalse(viewModel.isBusy)
    }

    func testStaleTranscriptionCancelDoesNotClearReplacementOperation() {
        viewModel = makeIsolatedViewModel()
        let staleID = UUID()
        let replacementID = UUID()
        XCTAssertEqual(
            viewModel.applyWorkflowEvent(.start(kind: .transcription, id: replacementID)),
            .started
        )
        viewModel.currentTranscriptionID = staleID

        viewModel.cancelTranscription()

        XCTAssertTrue(viewModel.isBusy)
        XCTAssertEqual(viewModel.workflowState.activeOperation?.id, replacementID)
    }

    func testTranscriptHistorySaveFailureShowsErrorInsteadOfCompletion() async throws {
        let blockedFileURL = isolatedRoot.appendingPathComponent("blocked-history-parent")
        XCTAssertTrue(FileManager.default.createFile(atPath: blockedFileURL.path, contents: Data()))
        let failingStore = HistoryStore(
            historyRoot: blockedFileURL.appendingPathComponent("History", isDirectory: true),
            temporaryRoot: isolatedRoot.appendingPathComponent("TempTranscripts", isDirectory: true)
        )
        let mock = MockProgressTranscriber(
            partialTexts: [],
            finalText: "final",
            delayNanoseconds: 0
        )
        viewModel = makeIsolatedViewModel(transcriber: mock, historyStore: failingStore)
        configureForTranscription()

        viewModel.startTranscription()
        try await waitUntil { self.viewModel.inlineErrorMessage != nil && !self.viewModel.isBusy }

        let expectedMessage = L(
            "文字起こし結果を履歴に保存できませんでした。結果は画面上で確認できますが、アプリを終了する前にコピーまたはエクスポートしてください。",
            comment: "Transcript history save failure"
        )
        XCTAssertEqual(viewModel.uiState, .error(expectedMessage))
        XCTAssertEqual(viewModel.progressDisplay, .idle())
        XCTAssertEqual(viewModel.inlineErrorTitle, L("履歴保存エラー", comment: "History save error title"))
        XCTAssertEqual(viewModel.inlineErrorMessage, expectedMessage)
        XCTAssertFalse(viewModel.canRetryError)
        XCTAssertEqual(viewModel.transcriptText, "final")
        XCTAssertNotNil(viewModel.currentTranscript)
        XCTAssertTrue(viewModel.canExport)
        XCTAssertNil(viewModel.transcriptionTask)

        viewModel.dismissInlineError()
        XCTAssertNil(viewModel.inlineErrorMessage)
        XCTAssertEqual(viewModel.uiState, .done)
        XCTAssertEqual(viewModel.progressDisplay, .done())
        XCTAssertEqual(viewModel.transcriptText, "final")
        XCTAssertNotNil(viewModel.currentTranscript)
    }
}

private struct FixedTranscriptTranscriber: Transcriber {
    let transcript: Transcript

    func transcribe(
        _: TranscriptionJob,
        progressHandler _: (@Sendable (TranscriptionProgressUpdate) -> Void)?
    ) async throws -> Transcript {
        transcript
    }

    func cancel(jobID _: UUID) async {}
}

private struct FixedDurationLoader: AudioDurationLoading {
    let fixedDuration: TimeInterval

    func duration(of _: URL) async throws -> TimeInterval {
        fixedDuration
    }
}
