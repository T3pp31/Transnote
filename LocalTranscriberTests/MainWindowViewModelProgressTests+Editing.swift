import XCTest

@testable import LocalTranscriber

extension MainWindowViewModelProgressTests {
    func testUpdateSegmentTextRebuildsFullText() {
        viewModel = makeIsolatedViewModel()
        let segmentIDs = [UUID(), UUID()]
        viewModel.currentTranscript = Transcript(
            sourceFileName: "test.wav",
            fullText: "old first\nold second",
            segments: [
                TranscriptSegment(id: segmentIDs[0], startTime: 0, endTime: 1, text: "old first"),
                TranscriptSegment(id: segmentIDs[1], startTime: 1, endTime: 2, text: "old second"),
            ]
        )

        viewModel.updateSegmentText(id: segmentIDs[1], text: "new second")

        XCTAssertEqual(viewModel.transcriptText, "old first\nnew second")
        XCTAssertEqual(viewModel.currentTranscript?.fullText, "old first\nnew second")
        XCTAssertTrue(viewModel.hasUnsavedChanges)
    }

    func testSegmentEditsMatchJoinedTextAcrossUnicodeAndEmptySegments() {
        viewModel = makeIsolatedViewModel()
        var segments = ["先頭\r", "", "e\u{301} 👨‍👩‍👧‍👦", "末尾\n行"].enumerated().map { index, text in
            TranscriptSegment(startTime: Double(index), endTime: Double(index + 1), text: text)
        }
        // 初回編集は、セグメント結合と異なる全文も従来どおり置き換える。
        viewModel.restoreTranscript(Transcript(sourceFileName: "test.wav", fullText: "別の全文", segments: segments))
        let edits: [(Int, String)] = [
            (0, "先頭\r更新"), (0, "先頭\r"), (0, ""),
            (1, "\u{301}🇯🇵"), (1, "\n\n"), (1, ""),
            (2, "👩🏽‍💻"), (2, "e\u{301}"), (2, ""),
            (3, "末尾\r\n次の行"), (3, ""), (3, "復元"),
            (0, "再び先頭"), (2, "中間"), (1, "空でなくなった行"),
        ]

        for (index, text) in edits {
            let snapshot = viewModel.currentTranscript
            let oldTexts = snapshot?.segments.map(\.text)
            segments[index].text = text
            viewModel.updateSegmentText(id: segments[index].id, text: text)

            let expected = segments.map(\.text).joined(separator: "\n")
            XCTAssertEqual(viewModel.transcriptText, expected)
            XCTAssertEqual(viewModel.currentTranscript?.fullText, expected)
            XCTAssertEqual(viewModel.currentTranscript?.segments.map(\.text), segments.map(\.text))
            XCTAssertEqual(viewModel.currentTranscript?.segments.map(\.id), segments.map(\.id))
            XCTAssertEqual(viewModel.currentTranscript?.segments.map(\.startTime), segments.map(\.startTime))
            XCTAssertEqual(viewModel.currentTranscript?.segments.map(\.endTime), segments.map(\.endTime))
            XCTAssertEqual(snapshot?.segments.map(\.text), oldTexts, "既存のスナップショットを変更しない")
        }
        XCTAssertEqual(viewModel.baselineTranscriptText, "別の全文")
        XCTAssertTrue(viewModel.hasUnsavedChanges)
        XCTAssertTrue(viewModel.canExport)
        XCTAssertTrue(viewModel.canCopyTranscript)
    }

    func testSegmentEditLocationIsInvalidatedByFullTextEditing() {
        viewModel = makeIsolatedViewModel()
        for count in [1, 3] {
            let initialSegments = (0..<count).map { index in
                TranscriptSegment(startTime: Double(index), endTime: Double(index + 1), text: "行\(index)")
            }
            viewModel.restoreTranscript(
                Transcript(sourceFileName: "test.wav", fullText: "元の全文", segments: initialSegments))
            let index = count - 1
            viewModel.updateSegmentText(id: initialSegments[index].id, text: "最初の編集")
            let editedFullText = "全文編集で長さが変わる 👨‍👩‍👧‍👦\n"
            viewModel.updateTranscriptText(editedFullText)
            XCTAssertEqual(viewModel.currentTranscript?.fullText, viewModel.transcriptText)

            var syncedSegments = viewModel.currentTranscript?.segments ?? []
            XCTAssertEqual(syncedSegments.count, count)
            syncedSegments[index].text = "セグメント編集へ戻る"
            viewModel.updateSegmentText(id: syncedSegments[index].id, text: syncedSegments[index].text)
            let expectedAfterSegmentEdit =
                count == 1
                ? "セグメント編集へ戻る"
                : "全文編集で長さが変わる 👨‍👩‍👧‍👦セグメント編集へ戻る\n"
            XCTAssertEqual(viewModel.transcriptText, expectedAfterSegmentEdit)
            XCTAssertEqual(viewModel.currentTranscript?.fullText, expectedAfterSegmentEdit)
            XCTAssertEqual(viewModel.currentTranscript?.segments[index].text, "セグメント編集へ戻る")
            // 再初期化後の差分置換も正しい位置へ適用する。
            syncedSegments[index].text = "もう一文字"
            viewModel.updateSegmentText(id: syncedSegments[index].id, text: syncedSegments[index].text)
            let expectedAfterSecondEdit =
                count == 1
                ? "もう一文字"
                : "全文編集で長さが変わる 👨‍👩‍👧‍👦もう一文字\n"
            XCTAssertEqual(viewModel.transcriptText, expectedAfterSecondEdit)
            XCTAssertEqual(viewModel.currentTranscript?.fullText, expectedAfterSecondEdit)
            XCTAssertEqual(viewModel.currentTranscript?.segments[index].text, "もう一文字")
        }
    }

    func testUpdateTranscriptTextSyncsMultiSegmentLinesOneToOne() {
        viewModel = makeTestMainWindowViewModel(
            fileAccess: SecurityScopedFileAccess(),
            settings: AppSettings()
        )
        let segments = [
            TranscriptSegment(startTime: 0, endTime: 1, text: "一行目"),
            TranscriptSegment(startTime: 1, endTime: 2, text: "二行目"),
            TranscriptSegment(startTime: 2, endTime: 3, text: "三行目"),
        ]
        viewModel.restoreTranscript(
            Transcript(sourceFileName: "sync.wav", fullText: "一行目\n二行目\n三行目", segments: segments)
        )

        viewModel.updateTranscriptText("一行目\n編集後の二行目\n三行目")

        XCTAssertEqual(viewModel.currentTranscript?.fullText, "一行目\n編集後の二行目\n三行目")
        XCTAssertEqual(viewModel.currentTranscript?.segments.map(\.text), ["一行目", "編集後の二行目", "三行目"])
        XCTAssertEqual(viewModel.currentTranscript?.segments.map(\.id), segments.map(\.id))
        XCTAssertEqual(viewModel.currentTranscript?.segments.map(\.startTime), [0, 1, 2])
        XCTAssertEqual(viewModel.currentTranscript?.segments.map(\.endTime), [1, 2, 3])
    }

    func testUpdateTranscriptTextSyncsInsertedAndDeletedLinesAnchoringUnchangedSegments() {
        viewModel = makeTestMainWindowViewModel(
            fileAccess: SecurityScopedFileAccess(),
            settings: AppSettings()
        )
        let segments = [
            TranscriptSegment(startTime: 0, endTime: 1, text: "先頭"),
            TranscriptSegment(startTime: 1, endTime: 2, text: "中間"),
            TranscriptSegment(startTime: 2, endTime: 3, text: "末尾"),
        ]
        viewModel.restoreTranscript(
            Transcript(sourceFileName: "sync.wav", fullText: "先頭\n中間\n末尾", segments: segments)
        )

        // 中間に複数行を挿入しても、先頭と末尾セグメントは元のまま保持される。
        viewModel.updateTranscriptText("先頭\n中間A\n中間B\n末尾")
        XCTAssertEqual(viewModel.currentTranscript?.segments.map(\.text), ["先頭", "中間A\n中間B", "末尾"])

        // 中間行を削除した場合も先頭と末尾は保持され、削除区間が空になる。
        viewModel.updateTranscriptText("先頭\n末尾")
        XCTAssertEqual(viewModel.currentTranscript?.segments.map(\.text), ["先頭", "", "末尾"])
    }

    func testUpdateTranscriptTextSyncsSingleLineEditAcrossMultipleSegments() {
        viewModel = makeTestMainWindowViewModel(
            fileAccess: SecurityScopedFileAccess(),
            settings: AppSettings()
        )
        let segments = [
            TranscriptSegment(startTime: 0, endTime: 1, text: "Hello"),
            TranscriptSegment(startTime: 1, endTime: 2, text: "world"),
            TranscriptSegment(startTime: 2, endTime: 3, text: "today"),
        ]
        viewModel.restoreTranscript(
            Transcript(sourceFileName: "en.wav", fullText: "Hello world today", segments: segments)
        )

        viewModel.updateTranscriptText("Hello Swift today")
        XCTAssertEqual(viewModel.currentTranscript?.segments.map(\.text), ["Hello", "Swift", "today"])

        // 日本語（空白区切りなし）の単一行編集でも旧テキストを残さず配分する。
        let jpSegments = [
            TranscriptSegment(startTime: 0, endTime: 1, text: "こんにちは"),
            TranscriptSegment(startTime: 1, endTime: 2, text: "世界"),
        ]
        viewModel.restoreTranscript(
            Transcript(sourceFileName: "ja.wav", fullText: "こんにちは世界", segments: jpSegments)
        )
        viewModel.updateTranscriptText("こんにちは日本")
        XCTAssertEqual(viewModel.currentTranscript?.segments.map(\.text), ["こんにちは", "日本"])
    }

    func testSegmentEditLocationIsInvalidatedWhenTranscriptIsReplaced() {
        viewModel = makeIsolatedViewModel()
        let first = TranscriptSegment(startTime: 0, endTime: 1, text: "先頭")
        var second = TranscriptSegment(startTime: 1, endTime: 2, text: "末尾")
        var transcript = Transcript(sourceFileName: "test.wav", fullText: "先頭\n末尾", segments: [first, second])
        viewModel.restoreTranscript(transcript)
        viewModel.updateSegmentText(id: second.id, text: "末尾の編集")

        // 同じ Transcript/segment ID でも、復元で順序と長さが変わり得る。
        second.text = "復元後は先頭"
        transcript.segments = [second, first]
        viewModel.restoreTranscript(transcript)
        viewModel.updateSegmentText(id: second.id, text: "復元後の編集")
        XCTAssertEqual(viewModel.transcriptText, "復元後の編集\n先頭")

        // 公開プロパティ経由の更新でも古い位置を使わない。
        viewModel.currentTranscript?.segments[0].text = "外部更新で長くなったテキスト"
        viewModel.updateSegmentText(id: second.id, text: "再編集")
        XCTAssertEqual(viewModel.transcriptText, "再編集\n先頭")
        XCTAssertEqual(viewModel.currentTranscript?.fullText, viewModel.transcriptText)
    }

    func testUnknownSegmentIDDoesNotChangeTranscriptOrEditLocation() {
        viewModel = makeIsolatedViewModel()
        viewModel.updateSegmentText(id: UUID(), text: "無視する")
        XCTAssertNil(viewModel.currentTranscript)
        XCTAssertEqual(viewModel.transcriptText, "")

        viewModel.restoreTranscript(Transcript(sourceFileName: "test.wav", fullText: "全文のみ"))
        viewModel.updateSegmentText(id: UUID(), text: "無視する")
        XCTAssertEqual(viewModel.transcriptText, "全文のみ")
        XCTAssertEqual(viewModel.currentTranscript?.fullText, "全文のみ")
        XCTAssertFalse(viewModel.hasUnsavedChanges)

        let segment = TranscriptSegment(startTime: 0, endTime: 1, text: "元")
        viewModel.restoreTranscript(Transcript(sourceFileName: "test.wav", fullText: "元", segments: [segment]))
        viewModel.updateSegmentText(id: segment.id, text: "編集")
        viewModel.updateSegmentText(id: UUID(), text: "無視する")
        XCTAssertEqual(viewModel.transcriptText, "編集")
        XCTAssertEqual(viewModel.currentTranscript?.fullText, "編集")
        XCTAssertEqual(viewModel.currentTranscript?.segments.first?.text, "編集")
        viewModel.updateSegmentText(id: segment.id, text: "")
        XCTAssertEqual(viewModel.transcriptText, "")
        XCTAssertEqual(viewModel.currentTranscript?.fullText, "")
        XCTAssertFalse(viewModel.canExport)
        XCTAssertFalse(viewModel.canCopyTranscript)
        viewModel.updateSegmentText(id: segment.id, text: "元")
        XCTAssertEqual(viewModel.transcriptText, "元")
        XCTAssertFalse(viewModel.hasUnsavedChanges)
    }

    // 外部音声・モデル不要の計測。固定の時間閾値は設けず、CI で連続入力のコストを記録する。
    func testMeasureRepeatedSegmentTextEditsInLongTranscript() {
        viewModel = makeIsolatedViewModel()
        let segments = (0..<3_000).map { index in
            TranscriptSegment(startTime: Double(index), endTime: Double(index + 1), text: "行\(index) 日本語と emoji 👩🏽‍💻")
        }
        let transcript = Transcript(
            sourceFileName: "long.wav",
            fullText: segments.map(\.text).joined(separator: "\n"),
            segments: segments
        )
        let id = segments[segments.count - 1].id

        measure {
            viewModel.restoreTranscript(transcript)
            for index in 0..<100 {
                viewModel.updateSegmentText(id: id, text: "入力\(index)")
            }
        }
        let expected = segments.dropLast().map(\.text).joined(separator: "\n") + "\n入力99"
        XCTAssertEqual(viewModel.transcriptText, expected)
        XCTAssertEqual(viewModel.currentTranscript?.fullText, expected)
        XCTAssertEqual(viewModel.currentTranscript?.segments.last?.text, "入力99")
    }

    func testSegmentSwitchUsesUpdatedBoundariesAndWhitespaceFlags() {
        viewModel = makeIsolatedViewModel()
        var segments = ["  ", "\n", "本文 👨‍👩‍👧‍👦"].enumerated().map { index, text in
            TranscriptSegment(startTime: Double(index), endTime: Double(index + 1), text: text)
        }
        viewModel.restoreTranscript(
            Transcript(sourceFileName: "switch.wav", fullText: "  \n\n\n本文 👨‍👩‍👧‍👦", segments: segments)
        )
        // 確定済みドラフトで長さ・非空白状態が変わった後も、切り替え先の前後本文と出力可否が一致すること。
        let edits: [(Int, String, Bool)] = [
            (2, "", false), (0, "長くなった先頭 e\u{301}", true), (1, " ", true),
            (0, "\t", false), (2, "x", true), (1, "中間🇯🇵", true), (2, "", true), (1, "", false),
        ]

        for (index, text, expectedCanExport) in edits {
            segments[index].text = text
            viewModel.updateSegmentText(id: segments[index].id, text: text)

            let expected = segments.map(\.text).joined(separator: "\n")
            XCTAssertEqual(viewModel.transcriptText, expected)
            XCTAssertEqual(viewModel.currentTranscript?.fullText, expected)
            XCTAssertEqual(viewModel.currentTranscript?.segments.map(\.text), segments.map(\.text))
            XCTAssertEqual(viewModel.canExport, expectedCanExport, "編集: \(index) \(text.debugDescription)")
        }
    }

    // 外部音声・モデル不要の計測。固定の時間閾値は設けず、CI で編集対象切り替えのコストを記録する。
    func testMeasureSegmentSwitchesInLongTranscript() {
        viewModel = makeIsolatedViewModel()
        var segments = (0..<3_000).map { index in
            TranscriptSegment(startTime: Double(index), endTime: Double(index + 1), text: "行\(index) 日本語と emoji 👩🏽‍💻")
        }
        let transcript = Transcript(
            sourceFileName: "long.wav",
            fullText: segments.map(\.text).joined(separator: "\n"),
            segments: segments
        )
        let targetIndices = [0, 2_999, 1_500, 10, 2_000, 1]

        measure {
            viewModel.restoreTranscript(transcript)
            for round in 0..<20 {
                for index in targetIndices {
                    viewModel.updateSegmentText(id: segments[index].id, text: "切替\(round)")
                }
            }
        }
        for index in targetIndices {
            segments[index].text = "切替19"
        }
        let expected = segments.map(\.text).joined(separator: "\n")
        XCTAssertEqual(viewModel.transcriptText, expected)
        XCTAssertEqual(viewModel.currentTranscript?.fullText, expected)
    }

    func testSegmentEditingDisplayPropertiesAvoidSegmentsCOWAndReflectDraftState() {
        viewModel = makeIsolatedViewModel()
        XCTAssertFalse(viewModel.hasTranscript)
        XCTAssertNil(viewModel.displaySegments)
        XCTAssertNil(viewModel.activeSegmentDraftID)
        XCTAssertNil(viewModel.activeSegmentDraftText)
        XCTAssertTrue(viewModel.isTranscriptTextEmpty)
        XCTAssertFalse(viewModel.canExport)
        XCTAssertFalse(viewModel.canCopyTranscript)

        let segments = [
            TranscriptSegment(startTime: 0, endTime: 1, text: "一行目"),
            TranscriptSegment(startTime: 1, endTime: 2, text: "二行目"),
        ]
        viewModel.restoreTranscript(
            Transcript(sourceFileName: "test.wav", fullText: "一行目\n二行目", segments: segments)
        )

        let initialPointer = viewModel.displaySegments.flatMap { $0.withUnsafeBufferPointer { $0.baseAddress } }
        XCTAssertNotNil(initialPointer)
        XCTAssertTrue(viewModel.hasTranscript)
        XCTAssertNil(viewModel.activeSegmentDraftID)
        XCTAssertNil(viewModel.activeSegmentDraftText)
        XCTAssertFalse(viewModel.isTranscriptTextEmpty)

        viewModel.updateSegmentText(id: segments[1].id, text: "編集1")
        let pointerAfterFirstEdit = viewModel.displaySegments.flatMap { $0.withUnsafeBufferPointer { $0.baseAddress } }
        XCTAssertEqual(pointerAfterFirstEdit, initialPointer)
        XCTAssertEqual(viewModel.activeSegmentDraftID, segments[1].id)
        XCTAssertEqual(viewModel.activeSegmentDraftText, "編集1")
        XCTAssertTrue(viewModel.hasTranscript)
        XCTAssertTrue(viewModel.canExport)
        XCTAssertTrue(viewModel.canCopyTranscript)
        XCTAssertFalse(viewModel.isTranscriptTextEmpty)

        viewModel.updateSegmentText(id: segments[1].id, text: "編集2")
        let pointerAfterSecondEdit = viewModel.displaySegments.flatMap { $0.withUnsafeBufferPointer { $0.baseAddress } }
        XCTAssertEqual(pointerAfterSecondEdit, initialPointer)
        XCTAssertEqual(viewModel.activeSegmentDraftText, "編集2")

        // 別セグメントへ移動すると直前のドラフトが displaySegments へ確定される。
        viewModel.updateSegmentText(id: segments[0].id, text: "")
        XCTAssertEqual(viewModel.displaySegments?[1].text, "編集2")
        XCTAssertEqual(viewModel.activeSegmentDraftID, segments[0].id)
        XCTAssertEqual(viewModel.activeSegmentDraftText, "")
        XCTAssertFalse(viewModel.isTranscriptTextEmpty)
        XCTAssertTrue(viewModel.canExport)

        // 単一セグメントで空白のみ・空文字にした場合の判定を検証する。
        let single = TranscriptSegment(startTime: 0, endTime: 1, text: "単独")
        viewModel.restoreTranscript(
            Transcript(sourceFileName: "single.wav", fullText: "単独", segments: [single])
        )
        viewModel.updateSegmentText(id: single.id, text: "   ")
        XCTAssertFalse(viewModel.isTranscriptTextEmpty)
        XCTAssertFalse(viewModel.canExport)
        XCTAssertFalse(viewModel.canCopyTranscript)

        viewModel.updateSegmentText(id: single.id, text: "")
        XCTAssertTrue(viewModel.isTranscriptTextEmpty)
        XCTAssertFalse(viewModel.canExport)
        XCTAssertFalse(viewModel.canCopyTranscript)

        viewModel.updateTranscriptText("全文更新")
        XCTAssertNil(viewModel.activeSegmentDraftID)
        XCTAssertNil(viewModel.activeSegmentDraftText)
        XCTAssertFalse(viewModel.isTranscriptTextEmpty)
        XCTAssertTrue(viewModel.canExport)
    }

    // body 再評価相当の読み取りを含めた連続セグメント編集コストを記録する。
    func testMeasureSegmentEditingBodyReadsInLongTranscript() {
        viewModel = makeIsolatedViewModel()
        let segments = (0..<3_000).map { index in
            TranscriptSegment(startTime: Double(index), endTime: Double(index + 1), text: "行\(index) 日本語と emoji 👩🏽‍💻")
        }
        let transcript = Transcript(
            sourceFileName: "long.wav",
            fullText: segments.map(\.text).joined(separator: "\n"),
            segments: segments
        )
        let id = segments[segments.count - 1].id

        measure {
            viewModel.restoreTranscript(transcript)
            let initialPointer = viewModel.displaySegments.flatMap { $0.withUnsafeBufferPointer { $0.baseAddress } }
            for index in 0..<100 {
                viewModel.updateSegmentText(id: id, text: "入力\(index)")
                XCTAssertTrue(viewModel.hasTranscript)
                XCTAssertTrue(viewModel.canExport)
                XCTAssertTrue(viewModel.canCopyTranscript)
                XCTAssertFalse(viewModel.isTranscriptTextEmpty)
                XCTAssertEqual(viewModel.activeSegmentDraftID, id)
                XCTAssertEqual(viewModel.activeSegmentDraftText, "入力\(index)")
                XCTAssertEqual(
                    viewModel.displaySegments.flatMap { $0.withUnsafeBufferPointer { $0.baseAddress } },
                    initialPointer
                )
            }
        }
        let expected = segments.dropLast().map(\.text).joined(separator: "\n") + "\n入力99"
        XCTAssertEqual(viewModel.transcriptText, expected)
        XCTAssertEqual(viewModel.currentTranscript?.fullText, expected)
        XCTAssertEqual(viewModel.currentTranscript?.segments.last?.text, "入力99")
    }

    func testSegmentEditPublishesChangeAndPreservesTranscriptTextAcrossReplacement() {
        viewModel = makeIsolatedViewModel()
        let first = TranscriptSegment(startTime: 0, endTime: 1, text: "先頭")
        let second = TranscriptSegment(startTime: 1, endTime: 2, text: "末尾")
        let transcript = Transcript(sourceFileName: "edit.wav", fullText: "先頭\n末尾", segments: [first, second])
        viewModel.restoreTranscript(transcript)

        var notifications = 0
        let cancellable = viewModel.objectWillChange.sink { _ in notifications += 1 }
        defer { cancellable.cancel() }

        viewModel.updateSegmentText(id: second.id, text: "更新1")
        viewModel.updateSegmentText(id: second.id, text: "更新12")
        XCTAssertEqual(notifications, 2, "連続セグメント編集で変更通知が毎回送出されること")
        XCTAssertEqual(viewModel.transcriptText, "先頭\n更新12")
        XCTAssertEqual(viewModel.currentTranscript?.fullText, "先頭\n更新12")
        XCTAssertTrue(viewModel.canExport)

        // 不明 ID では不要な通知を出さない。
        viewModel.updateSegmentText(id: UUID(), text: "無視")
        XCTAssertEqual(notifications, 2)

        // currentTranscript を別インスタンスへ差し替えても transcriptText が空落ちしないこと。
        viewModel.currentTranscript = Transcript(sourceFileName: "other.wav", fullText: "別本文")
        XCTAssertEqual(viewModel.transcriptText, "先頭\n更新12")
    }

    func testSegmentEditDraftFlushesAcrossSegmentSwitchesAndPreservesHeldSnapshots() {
        viewModel = makeIsolatedViewModel()
        let first = TranscriptSegment(startTime: 0, endTime: 1, text: "先頭")
        let middle = TranscriptSegment(startTime: 1, endTime: 2, text: "中間")
        let last = TranscriptSegment(startTime: 2, endTime: 3, text: "末尾")
        let initial = Transcript(sourceFileName: "draft.wav", fullText: "先頭\n中間\n末尾", segments: [first, middle, last])
        viewModel.restoreTranscript(initial)

        // スナップショットを保持したまま同一セグメントを連続編集しても整合性を保つ。
        let heldSnapshot = viewModel.currentTranscript
        viewModel.updateSegmentText(id: last.id, text: "末尾1")
        viewModel.updateSegmentText(id: last.id, text: "末尾12")
        viewModel.updateSegmentText(id: last.id, text: "末尾123")
        XCTAssertEqual(heldSnapshot?.segments.map(\.text), ["先頭", "中間", "末尾"])
        XCTAssertEqual(viewModel.transcriptText, "先頭\n中間\n末尾123")
        XCTAssertEqual(viewModel.currentTranscript?.segments.map(\.text), ["先頭", "中間", "末尾123"])

        // 別セグメントへ移ると直前ドラフトが確定し、両方の編集が保持される。
        viewModel.updateSegmentText(id: first.id, text: "新しい先頭")
        XCTAssertEqual(viewModel.transcriptText, "新しい先頭\n中間\n末尾123")
        XCTAssertEqual(viewModel.currentTranscript?.segments.map(\.text), ["新しい先頭", "中間", "末尾123"])
    }
}
