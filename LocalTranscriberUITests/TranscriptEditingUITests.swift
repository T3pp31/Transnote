import AppKit
import XCTest

/// 文字起こし結果の編集（セグメント編集・全文編集モード）の UI 経路を検証する。
/// feature-map: transcript-edit
final class TranscriptEditingUITests: XCTestCase {

    private var launchedApp: XCUIApplication?

    override func tearDown() {
        if let app = launchedApp {
            UITestSupport.terminateAndWait(app)
        }
        launchedApp = nil
        super.tearDown()
    }

    private func trackLaunch(
        scenario: String? = nil,
        resetState: Bool = true
    ) -> XCUIApplication {
        let app = UITestSupport.launch(scenario: scenario, resetState: resetState)
        launchedApp = app
        return app
    }

    private func trackLaunchAndComplete() -> XCUIApplication {
        let app = UITestSupport.launchAndCompleteTranscription()
        launchedApp = app
        return app
    }

    func testSegmentTextEditIsAccepted() {
        let app = trackLaunchAndComplete()

        // セグメント行のテキストフィールドを直接編集する
        let firstRow = app.descendants(matching: .any)[UITestID.segmentRow(index: 0)]
        XCTAssertTrue(firstRow.waitForExistence(timeout: 5))
        let textField = firstRow.textFields.firstMatch
        XCTAssertTrue(textField.exists, "セグメント行のテキストフィールドが見つかりません")

        textField.tap()
        // 既存テキストを全選択して ASCII の編集内容に置き換える（日本語 IME の影響を避ける）
        textField.typeKey("a", modifierFlags: [.command])
        textField.typeText("edited segment")

        // 別の行をクリックしてフォーカスを外し、編集を確定させる
        let secondRow = app.descendants(matching: .any)[UITestID.segmentRow(index: 1)]
        secondRow.textFields.firstMatch.tap()

        XCTAssertEqual(
            textField.value as? String,
            "edited segment",
            "セグメント編集内容が保持されていません"
        )
    }

    func testDisplayModePickerSwitchesToTextEditor() {
        let app = trackLaunchAndComplete()

        // 表示モードピッカーで「編集」を選ぶと全文エディタが現れる
        let picker = app.descendants(matching: .any)[UITestID.displayModePicker]
        XCTAssertTrue(picker.waitForExistence(timeout: 5), "表示モードピッカーが見つかりません")

        // segmented picker の各セグメントは macOS では radio button として公開される。
        // 個別セグメントには識別子を付与できないため、表示順 index（0: セグメント, 1: 編集）で選択する。
        let editSegment = app.radioButtons.element(boundBy: 1)
        XCTAssertTrue(editSegment.waitForExistence(timeout: 5), "ピッカーの編集セグメントが見つかりません")
        editSegment.tap()

        let editor = app.textViews[UITestID.transcriptTextEditor]
        XCTAssertTrue(
            editor.waitForExistence(timeout: 5),
            "編集モードに切り替わらず全文エディタが現れませんでした"
        )

        guard let currentValue = editor.value as? String else {
            XCTFail("全文エディタの内容を取得できません")
            return
        }
        XCTAssertTrue(
            currentValue.contains(UITestFixtureText.firstSegment),
            "全文エディタに fixture の本文が含まれていません"
        )
    }

    func testCopyButtonShowsToast() {
        let app = trackLaunchAndComplete()

        let copyButton = app.buttons[UITestID.copyButton]
        XCTAssertTrue(copyButton.waitForExistence(timeout: 5), "コピーボタンが見つかりません")
        XCTAssertTrue(copyButton.isEnabled, "完了後にコピーボタンが無効のままです")
        copyButton.tap()

        let toast = app.descendants(matching: .any)[UITestID.toast]
        XCTAssertTrue(
            toast.waitForExistence(timeout: 5),
            "コピー後のトーストが表示されませんでした"
        )
        XCTAssertEqual(
            NSPasteboard.general.string(forType: .string),
            UITestFixtureText.fullText,
            "コピー後のペーストボード内容が fixture の文字起こし結果と一致しません"
        )
    }
}
