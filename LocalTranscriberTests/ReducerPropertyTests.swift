import XCTest

@testable import LocalTranscriber

/// 決定論的シード付き PRNG でランダムイベント列を投入し、
/// 4 つの純粋 Reducer の状態機械不変条件を検証するプロパティベーステスト。
final class ReducerPropertyTests: XCTestCase {
    private struct SeededRNG {
        private var state: UInt64

        init(seed: UInt64) {
            self.state = seed
        }

        mutating func next() -> UInt64 {
            state &+= 0x9E37_79B9_7F4A_7C15
            var z = state
            z = (z ^ (z >> 30)) &* 0xBF58_476D_1CE4_E5B9
            z = (z ^ (z >> 27)) &* 0x94D0_49BB_1331_11EB
            return z ^ (z >> 31)
        }

        mutating func int(in range: Range<Int>) -> Int {
            let span = UInt64(range.upperBound - range.lowerBound)
            return range.lowerBound + Int(next() % span)
        }

        mutating func bool() -> Bool {
            (next() & 1) == 1
        }
    }

    func testWorkflowReducerInvariantsUnderRandomEventSequences() {
        let kinds: [WorkflowOperationKind] = [.importing, .transcription, .modelDownload]
        var rng = SeededRNG(seed: 0x574F_524B_464C_4F57)

        for trial in 0..<25 {
            var state = WorkflowState()
            let knownIDs = (0..<4).map { _ in UUID() }

            for step in 0..<80 {
                let previous = state
                let kind = kinds[rng.int(in: 0..<kinds.count)]
                let id = knownIDs[rng.int(in: 0..<knownIDs.count)]
                let choice = rng.int(in: 0..<3)

                switch choice {
                case 0:
                    let effect = WorkflowReducer.reduce(&state, event: .start(kind: kind, id: id))
                    if let active = previous.activeOperation {
                        XCTAssertEqual(effect, .rejectedBusy(active: active.kind), "trial=\(trial) step=\(step)")
                        XCTAssertEqual(state, previous, "排他中は状態が変わらないこと")
                    } else {
                        XCTAssertEqual(effect, .started, "trial=\(trial) step=\(step)")
                        XCTAssertEqual(state.activeOperation, WorkflowOperation(kind: kind, id: id))
                    }

                case 1:
                    let effect = WorkflowReducer.reduce(&state, event: .finish(kind: kind, id: id))
                    if previous.activeOperation == WorkflowOperation(kind: kind, id: id) {
                        XCTAssertEqual(effect, .finished)
                        XCTAssertTrue(state.isIdle)
                    } else {
                        XCTAssertEqual(effect, .ignored)
                        XCTAssertEqual(state, previous, "不一致の finish は状態を壊さないこと")
                    }

                default:
                    let effect = WorkflowReducer.reduce(&state, event: .cancel(kind: kind, id: id))
                    if previous.activeOperation == WorkflowOperation(kind: kind, id: id) {
                        XCTAssertEqual(effect, .cancelled)
                        XCTAssertTrue(state.isIdle)
                    } else {
                        XCTAssertEqual(effect, .ignored)
                        XCTAssertEqual(state, previous)
                    }
                }

                XCTAssertEqual(state.isIdle, state.activeOperation == nil)
            }
        }
    }

    func testDocumentReducerInvariantsUnderRandomEventSequences() {
        let samples = ["", "   ", "hello", "あいうえお", "first\nsecond", "改行\nテスト\n3行目"]
        var rng = SeededRNG(seed: 0x444F_4355_4D45_4E54)

        for trial in 0..<20 {
            var state = DocumentState()
            for step in 0..<60 {
                let action = rng.int(in: 0..<9)
                switch action {
                case 0:
                    let text = samples[rng.int(in: 0..<samples.count)]
                    _ = DocumentReducer.reduce(&state, event: .setPartialTranscriptText(text))
                case 1:
                    let transcript = makeRandomTranscript(rng: &rng, samples: samples)
                    _ = DocumentReducer.reduce(&state, event: .completeTranscription(transcript))
                case 2:
                    if let segments = state.displaySegments, !segments.isEmpty {
                        let segment = segments[rng.int(in: 0..<segments.count)]
                        let newText = samples[rng.int(in: 0..<samples.count)]
                        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: segment.id, text: newText))
                    } else {
                        _ = DocumentReducer.reduce(&state, event: .updateSegmentText(id: UUID(), text: "ignored"))
                    }
                case 3:
                    let newText = samples[rng.int(in: 0..<samples.count)]
                    _ = DocumentReducer.reduce(&state, event: .updateFullText(newText))
                case 4:
                    _ = DocumentReducer.reduce(&state, event: .setEditingTranscript(rng.bool()))
                case 5:
                    _ = DocumentReducer.reduce(&state, event: .prepareTranscription)
                case 6:
                    _ = DocumentReducer.reduce(&state, event: .resetForNewContent)
                case 7:
                    // 編集中ドラフトを含む任意の状態から、セグメント数の異なる履歴を復元する。
                    let transcript = makeRandomTranscript(rng: &rng, samples: samples)
                    _ = DocumentReducer.reduce(&state, event: .restore(transcript))
                default:
                    if let current = state.currentTranscript {
                        _ = DocumentReducer.reduce(&state, event: .commitExport(current))
                    }
                }

                // 不変条件: hasNonEmptyTranscriptText と isTranscriptTextEmpty は常に transcriptText と整合する
                let expectedNonEmpty = state.transcriptText.unicodeScalars.contains {
                    !CharacterSet.whitespacesAndNewlines.contains($0)
                }
                XCTAssertEqual(
                    state.hasNonEmptyTranscriptText,
                    expectedNonEmpty,
                    "trial=\(trial) step=\(step) text=\(state.transcriptText.debugDescription)"
                )
                XCTAssertEqual(
                    state.isTranscriptTextEmpty,
                    state.transcriptText.isEmpty,
                    "trial=\(trial) step=\(step)"
                )
                // 不変条件: Transcript 保持中は表示テキストと Transcript 全文が食い違わない
                if let transcript = state.currentTranscript {
                    XCTAssertEqual(
                        state.transcriptText,
                        transcript.fullText,
                        "trial=\(trial) step=\(step) Transcript 保持中は表示テキストと全文が一致すること"
                    )
                }
                if let draftID = state.activeSegmentDraftID {
                    XCTAssertNotNil(state.currentTranscript, "draft がある間は transcript が存在すること")
                    XCTAssertTrue(
                        state.currentTranscript?.segments.contains(where: { $0.id == draftID }) == true,
                        "activeSegmentDraftID は実在セグメントを指すこと"
                    )
                }
            }
        }
    }

    func testPlaybackReducerInvariantsUnderRandomEventSequences() {
        var rng = SeededRNG(seed: 0x504C_4159_4241_434B)
        let segmentIDs = (0..<3).map { _ in UUID() }

        for _ in 0..<20 {
            var state = PlaybackState()
            for _ in 0..<60 {
                let previous = state
                let id = segmentIDs[rng.int(in: 0..<segmentIDs.count)]
                let effect: PlaybackEffect
                switch rng.int(in: 0..<6) {
                case 0:
                    effect = PlaybackReducer.reduce(&state, event: .start(segmentID: id, positionText: "00:01"))
                    XCTAssertEqual(state.segmentID, id)
                    XCTAssertFalse(state.isPaused)
                case 1:
                    effect = PlaybackReducer.reduce(&state, event: .finish(segmentID: id))
                    if previous.segmentID == id {
                        XCTAssertNil(state.segmentID)
                        XCTAssertFalse(state.isPaused)
                        XCTAssertEqual(state.positionText, "")
                    }
                case 2:
                    effect = PlaybackReducer.reduce(&state, event: .pause)
                case 3:
                    effect = PlaybackReducer.reduce(&state, event: .resume)
                case 4:
                    effect = PlaybackReducer.reduce(&state, event: .stop)
                    XCTAssertNil(state.segmentID)
                    XCTAssertFalse(state.isPaused)
                default:
                    effect = PlaybackReducer.reduce(&state, event: .updatePositionText("00:0\(rng.int(in: 0..<9))"))
                }

                if effect == .unchanged {
                    XCTAssertEqual(state, previous, "unchanged 返却時は状態が変化しないこと")
                }
            }
        }
    }

    func testFeedbackReducerInvariantsUnderRandomEventSequences() {
        var rng = SeededRNG(seed: 0x4645_4544_4241_434B)
        let toastIDs = (0..<3).map { _ in UUID() }

        for _ in 0..<20 {
            var state = FeedbackState()
            for _ in 0..<60 {
                let id = toastIDs[rng.int(in: 0..<toastIDs.count)]
                switch rng.int(in: 0..<7) {
                case 0:
                    _ = FeedbackReducer.reduce(&state, event: .clearErrors)
                case 1:
                    _ = FeedbackReducer.reduce(
                        &state,
                        event: .presentInline(title: "Inline", message: "msg", canRetry: rng.bool())
                    )
                case 2:
                    _ = FeedbackReducer.reduce(&state, event: .presentCritical(title: "Critical", message: "boom"))
                case 3:
                    _ = FeedbackReducer.reduce(&state, event: .dismissInline)
                case 4:
                    _ = FeedbackReducer.reduce(&state, event: .dismissCritical)
                case 5:
                    _ = FeedbackReducer.reduce(
                        &state,
                        event: .showToast(id: id, text: "saved", icon: "checkmark", hasAction: rng.bool())
                    )
                default:
                    _ = FeedbackReducer.reduce(&state, event: .dismissToast(id: id))
                }

                // 不変条件: inline と critical は同時に存在しない
                XCTAssertFalse(
                    state.inlineErrorMessage != nil && state.criticalErrorMessage != nil,
                    "inline エラーと critical エラーは排他的であること"
                )
                if state.inlineErrorMessage == nil {
                    XCTAssertFalse(state.canRetryError, "inline エラーが無いときは canRetryError は false")
                }
            }
        }
    }

    private func makeRandomTranscript(rng: inout SeededRNG, samples: [String]) -> Transcript {
        let count = rng.int(in: 1..<4)
        let texts = (0..<count).map { _ in samples[rng.int(in: 0..<samples.count)] }
        return makeTranscript(segmentTexts: texts)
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
            sourceFileName: "property-test.wav",
            fullText: segmentTexts.joined(separator: "\n"),
            segments: segments
        )
    }
}
