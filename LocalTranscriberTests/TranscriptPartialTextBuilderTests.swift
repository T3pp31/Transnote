import XCTest

@testable import LocalTranscriber

final class TranscriptPartialTextBuilderTests: XCTestCase {
    func testJoinedPresentableTextRemovesSpecialTokens() {
        let text = TranscriptPartialTextBuilder.joinedPresentableText(from: [
            "<|startoftranscript|><|ja|><|transcribe|><|0.00|>こんにちは<|2.00|>",
            "<|startoftranscript|><|nocaptions|><|endoftext|>",
        ])

        XCTAssertEqual(text, "こんにちは")
    }

    func testAppendPresentableWindowTextAccumulatesAcrossCalls() {
        var accumulated = ""

        let first = TranscriptPartialTextBuilder.appendPresentableWindowText(
            from: ["こんにちは"],
            to: &accumulated
        )
        let second = TranscriptPartialTextBuilder.appendPresentableWindowText(
            from: ["世界"],
            to: &accumulated
        )

        XCTAssertEqual(first, "こんにちは")
        XCTAssertEqual(second, "こんにちは 世界")
        XCTAssertEqual(accumulated, "こんにちは 世界")
    }

    func testAppendPresentableWindowTextIgnoresTagOnlySegments() {
        var accumulated = ""

        let result = TranscriptPartialTextBuilder.appendPresentableWindowText(
            from: ["<|startoftranscript|><|nocaptions|><|endoftext|>"],
            to: &accumulated
        )

        XCTAssertNil(result)
        XCTAssertTrue(accumulated.isEmpty)
    }

    func testAppendPresentableWindowTextIgnoresEmptyWindowsAfterText() {
        let original = String(repeating: "既存のテキスト🙂", count: 32)
        var accumulated = original
        let emptyWindows: [[String]] = [
            [],
            ["", " \t\n "],
            ["<|startoftranscript|><|nocaptions|><|endoftext|>"],
        ]

        for window in emptyWindows {
            let result = TranscriptPartialTextBuilder.appendPresentableWindowText(
                from: window,
                to: &accumulated
            )
            XCTAssertNil(result)
            XCTAssertEqual(accumulated, original)
        }

        let result = TranscriptPartialTextBuilder.appendPresentableWindowText(
            from: [" 次のテキスト "],
            to: &accumulated
        )
        XCTAssertEqual(result, original + " 次のテキスト")
        XCTAssertEqual(accumulated, original + " 次のテキスト")
    }

    func testAppendPresentableWindowTextAccumulatesManyUnicodeWindows() {
        let windowTexts = (0..<1_000).map { index in
            "窓\(index) " + String(repeating: "日本語🙂e\u{301}", count: 16)
        }
        var accumulated = ""
        for window in windowTexts {
            // 戻り値を保持せず、一意参照の累積バッファへの追記を繰り返す。
            _ = TranscriptPartialTextBuilder.appendPresentableWindowText(
                from: [" <|ja|>\(window)<|endoftext|> "],
                to: &accumulated
            )
        }

        let expected = windowTexts.joined(separator: " ")
        XCTAssertEqual(accumulated, expected)

        // ヒープ上の累積テキストを共有していても、前のスナップショットは変化しない。
        let snapshot = accumulated
        let result = TranscriptPartialTextBuilder.appendPresentableWindowText(
            from: ["最後"],
            to: &accumulated
        )
        XCTAssertEqual(snapshot, expected)
        XCTAssertEqual(result, expected + " 最後")
        XCTAssertEqual(accumulated, expected + " 最後")
    }

    func testAccumulatorSerializesConcurrentWindowCallbacks() {
        let accumulator = TranscriptPartialTextAccumulator()
        let iterationCount = 200

        DispatchQueue.concurrentPerform(iterations: iterationCount) { index in
            _ = accumulator.appendPresentableWindowText(from: ["テキスト\(index)"])
        }
        let final = accumulator.appendPresentableWindowText(from: ["最後"])

        for index in 0..<iterationCount {
            XCTAssertTrue(final?.contains("テキスト\(index)") == true, "missing \(index)")
        }
        XCTAssertTrue(final?.contains("最後") == true)
    }

    // MARK: - Differential tests (legacy [String] impl vs new String impl)

    /// 旧実装のインライン復元。新実装と挙動同一を検証するために使用。
    private func legacyAppend(from segmentTexts: [String], to accumulated: inout [String]) -> String? {
        let windowText = TranscriptPartialTextBuilder.joinedPresentableText(from: segmentTexts)
        guard !windowText.isEmpty else { return nil }
        accumulated.append(windowText)
        let partialText = accumulated.joined(separator: " ")
        return TranscriptTextSanitizer.presentableText(from: partialText)
    }

    func testDifferential_SingleSegment() {
        let inputs = [
            "こんにちは",
            "<|startoftranscript|><|ja|>こんにちは",
            "",
            "  spaces   here  ",
            "<|startoftranscript|><|nocaptions|>",
        ]
        for input in inputs {
            var oldAcc: [String] = []
            var newAcc = ""
            let oldResult = legacyAppend(from: [input], to: &oldAcc)
            let newResult = TranscriptPartialTextBuilder.appendPresentableWindowText(from: [input], to: &newAcc)
            XCTAssertEqual(oldResult, newResult, "Mismatch at input: \(input)")
        }
    }

    func testDifferential_MultiSegment_Window() {
        // 1 ウィンドウに複数セグメントを含むケース
        let windowInputs: [[String]] = [
            ["第一段", "第二段"],
            ["<|startoftranscript|><|ja|>第三段", "第四段"],
        ]
        var oldAcc: [String] = []
        var newAcc = ""
        for window in windowInputs {
            let oldResult = legacyAppend(from: window, to: &oldAcc)
            let newResult = TranscriptPartialTextBuilder.appendPresentableWindowText(from: window, to: &newAcc)
            XCTAssertEqual(oldResult, newResult, "Mismatch at window: \(window)")
        }
    }

    func testDifferential_MultiWindow_MixedTokens() {
        let windowTexts: [[String]] = [
            ["<|startoftranscript|><|ja|>第一段"],
            ["<|startoftranscript|><|nocaptions|>第二段"],
            ["第三段"],
            ["<|startoftranscript|><|en|>fourth"],
            ["  spaces   here  "],
        ]
        var oldAcc: [String] = []
        var newAcc = ""
        for window in windowTexts {
            let oldResult = legacyAppend(from: window, to: &oldAcc)
            let newResult = TranscriptPartialTextBuilder.appendPresentableWindowText(from: window, to: &newAcc)
            XCTAssertEqual(oldResult, newResult, "Mismatch at window: \(window)")
        }
    }

    func testDifferential_AllTagOnlyWindows() {
        let windowTexts: [[String]] = [
            ["<|startoftranscript|><|nocaptions|>"],
            ["<|startoftranscript|>"],
            ["<|endoftranscript|>"],
        ]
        var oldAcc: [String] = []
        var newAcc = ""
        for window in windowTexts {
            let oldResult = legacyAppend(from: window, to: &oldAcc)
            let newResult = TranscriptPartialTextBuilder.appendPresentableWindowText(from: window, to: &newAcc)
            XCTAssertEqual(oldResult, newResult, "Mismatch at window: \(window)")
            XCTAssertNil(newResult)
        }
    }

    func testDifferential_100Windows() {
        var oldAcc: [String] = []
        var newAcc = ""
        for i in 0..<100 {
            let timestamp = String(format: "%.2f", Double(i) * 0.5)
            let input = "<|startoftranscript|><|ja|><|\(timestamp)|>セグ\(i)"
            let oldResult = legacyAppend(from: [input], to: &oldAcc)
            let newResult = TranscriptPartialTextBuilder.appendPresentableWindowText(from: [input], to: &newAcc)
            XCTAssertEqual(oldResult, newResult, "Mismatch at index: \(i)")
        }
    }
}
