import AppKit
import XCTest

/// 文字起こし履歴の保存・表示・検索の UI 経路を検証する。
/// feature-map: history
final class HistoryUITests: XCTestCase {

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

    @discardableResult
    private func openHistory(
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> XCUIElement {
        let historyButton = app.buttons[UITestID.historyButton]
        XCTAssertTrue(historyButton.waitForExistence(timeout: 5), file: file, line: line)
        XCTAssertTrue(
            UITestSupport.waitForEnabled(historyButton),
            "履歴ボタンが有効になりませんでした",
            file: file,
            line: line
        )
        historyButton.tap()

        let searchField = app.textFields[UITestID.historySearchField]
        XCTAssertTrue(
            searchField.waitForExistence(timeout: 10),
            "履歴シートの検索フィールドが見つかりません",
            file: file,
            line: line
        )
        return searchField
    }

    func testCompletedTranscriptionAppearsInHistoryAndIsSearchable() {
        let app = trackLaunchAndComplete()
        let searchField = openHistory(in: app)

        // 完了した文字起こしが履歴に表示される（fixture のファイル名で確認）
        let list = app.descendants(matching: .any)[UITestID.historyList]
        XCTAssertTrue(list.waitForExistence(timeout: 10), "履歴リストが見つかりません")
        let fileNameText = list.staticTexts[UITestFixtureText.audioFileName]
        XCTAssertTrue(
            fileNameText.waitForExistence(timeout: 10),
            "履歴に fixture のファイル名が表示されませんでした"
        )

        // シートを閉じるとメイン画面に戻る。入力後は日本語 IME の候補ウィンドウが
        // 残る環境があるため、閉じる操作は検索語を入力する前に確認する。
        let closeButton = app.buttons[UITestID.historyCloseButton]
        XCTAssertTrue(closeButton.exists, "履歴シートの閉じるボタンが見つかりません")
        closeButton.tap()
        XCTAssertTrue(
            UITestSupport.waitForDisappearance(searchField),
            "履歴シートが閉じられませんでした"
        )

        // ファイル名に一致する検索語では残る。日本語 IME 環境では入力後の候補
        // ウィンドウが以降のキー入力を遮ることがあるため、1回の起動では1回だけ入力する。
        let reopenedSearchField = openHistory(in: app)
        XCTAssertTrue(reopenedSearchField.waitForExistence(timeout: 10))
        reopenedSearchField.tap()
        reopenedSearchField.typeText("fixture")
        XCTAssertTrue(
            fileNameText.waitForExistence(timeout: 5),
            "一致する検索語で履歴が消えてしまいました"
        )

        // 永続化済みの履歴を保持したまま起動し直し、今度は一致しない検索語だけを入力する。
        UITestSupport.terminateAndWait(app)
        launchedApp = nil
        let relaunchedApp = trackLaunch(
            scenario: UITestScenarioName.transcriptionSuccess,
            resetState: false
        )
        // 直前の terminate は正常終了ではないため復旧アラートが出る。永続履歴は残したまま、
        // 一時データだけ破棄して履歴シートを開ける状態にする。
        let discardRecoveryButton = relaunchedApp.buttons["action-button-2"]
        if discardRecoveryButton.waitForExistence(timeout: 3) {
            discardRecoveryButton.tap()
            XCTAssertTrue(UITestSupport.waitForDisappearance(discardRecoveryButton, timeout: 5))
        }
        let relaunchedSearchField = openHistory(in: relaunchedApp)
        let relaunchedList = relaunchedApp.descendants(matching: .any)[UITestID.historyList]
        XCTAssertTrue(relaunchedList.waitForExistence(timeout: 10), "履歴リストが見つかりません")
        let relaunchedFileNameText = relaunchedList.staticTexts[UITestFixtureText.audioFileName]
        XCTAssertTrue(
            relaunchedFileNameText.waitForExistence(timeout: 10),
            "再起動後に履歴が保持されていません"
        )

        relaunchedSearchField.tap()
        relaunchedSearchField.typeText("zzzznotfound")
        XCTAssertTrue(
            UITestSupport.waitForDisappearance(relaunchedFileNameText, timeout: 10),
            "一致しない検索語でも履歴が残っています"
        )
    }

    func testHistoryIsEmptyBeforeFirstTranscription() {
        let app = trackLaunch(scenario: UITestScenarioName.transcriptionSuccess)

        let historyButton = app.buttons[UITestID.historyButton]
        XCTAssertTrue(historyButton.waitForExistence(timeout: 10))
        historyButton.tap()

        let searchField = app.textFields[UITestID.historySearchField]
        XCTAssertTrue(searchField.waitForExistence(timeout: 10))

        // resetState により履歴は空。fixture のファイル名は履歴リスト内に表示されない
        // （fixture は選択済みのためメイン画面には出るので、リスト内に限定して検査する）
        let historyList = app.descendants(matching: .any)[UITestID.historyList]
        let fileNameText = historyList.staticTexts[UITestFixtureText.audioFileName]
        XCTAssertFalse(fileNameText.exists, "未実行なのに履歴へ項目が表示されています")
    }

    func testSelectingHistoryRestoresTranscriptAfterConfirmation() {
        let app = trackLaunchAndComplete()

        let firstRow = app.descendants(matching: .any)[UITestID.segmentRow(index: 0)]
        XCTAssertTrue(firstRow.waitForExistence(timeout: 5))
        let textField = firstRow.textFields.firstMatch
        textField.tap()
        textField.typeKey("a", modifierFlags: [.command])
        textField.typeText("edited current text")
        XCTAssertEqual(textField.value as? String, "edited current text")

        let historyButton = app.buttons[UITestID.historyButton]
        XCTAssertTrue(historyButton.waitForExistence(timeout: 5))
        historyButton.tap()

        let searchField = app.textFields[UITestID.historySearchField]
        XCTAssertTrue(searchField.waitForExistence(timeout: 10))
        let list = app.descendants(matching: .any)[UITestID.historyList]
        XCTAssertTrue(list.waitForExistence(timeout: 10), "履歴リストが見つかりません")
        let historyRowButton = list.buttons[UITestID.historyRestoreButton(index: 0)]
        XCTAssertTrue(
            historyRowButton.waitForExistence(timeout: 10),
            "履歴項目が復元操作として表示されませんでした"
        )
        historyRowButton.tap()

        let replaceButton = app.buttons["action-button-1"]
        XCTAssertTrue(
            replaceButton.waitForExistence(timeout: 5),
            "履歴復元前の置き換え確認が表示されませんでした"
        )
        let cancelButton = app.buttons["action-button-2"]
        XCTAssertTrue(cancelButton.exists, "置き換え確認のキャンセルボタンが見つかりません")
        cancelButton.tap()
        XCTAssertTrue(searchField.exists, "キャンセル後に履歴シートが閉じています")
        XCTAssertEqual(
            firstRow.textFields.firstMatch.value as? String,
            "edited current text",
            "キャンセル後に編集中の内容が失われています"
        )

        historyRowButton.tap()
        XCTAssertTrue(
            replaceButton.waitForExistence(timeout: 5),
            "履歴項目の再選択で置き換え確認が再表示されませんでした"
        )
        replaceButton.tap()

        XCTAssertTrue(
            UITestSupport.waitForDisappearance(searchField),
            "履歴復元後に履歴シートが閉じられませんでした"
        )
        let restoredFirstRow = app.descendants(matching: .any)[UITestID.segmentRow(index: 0)]
        XCTAssertTrue(
            restoredFirstRow.waitForExistence(timeout: 5),
            "履歴復元後のセグメント表示が見つかりません"
        )
        XCTAssertEqual(
            restoredFirstRow.textFields.firstMatch.value as? String,
            UITestFixtureText.firstSegment,
            "履歴の原文ではなく編集中の内容が残っています"
        )
        let copyButton = app.buttons[UITestID.copyButton]
        XCTAssertTrue(copyButton.waitForExistence(timeout: 5), "履歴復元後のコピーボタンが見つかりません")
        copyButton.tap()
        XCTAssertEqual(
            NSPasteboard.general.string(forType: .string),
            UITestFixtureText.fullText,
            "履歴復元後の全文がコピーへ反映されていません"
        )
    }

    func testSelectingHistoryWithoutCurrentTranscriptRestoresWithoutConfirmation() {
        let app = trackLaunchAndComplete()
        XCTAssertTrue(UITestSupport.quitAndWait(app), "⌘Q でアプリを正常終了できませんでした")
        launchedApp = nil

        let relaunchedApp = trackLaunch(
            scenario: UITestScenarioName.transcriptionSuccess,
            resetState: false
        )
        let historyButton = relaunchedApp.buttons[UITestID.historyButton]
        XCTAssertTrue(historyButton.waitForExistence(timeout: 5))
        XCTAssertTrue(
            UITestSupport.waitForEnabled(historyButton),
            "履歴ボタンが有効になりませんでした"
        )
        historyButton.tap()

        let searchField = relaunchedApp.textFields[UITestID.historySearchField]
        XCTAssertTrue(searchField.waitForExistence(timeout: 10))
        let list = relaunchedApp.descendants(matching: .any)[UITestID.historyList]
        XCTAssertTrue(list.waitForExistence(timeout: 10), "履歴リストが見つかりません")
        let historyRowButton = list.buttons[UITestID.historyRestoreButton(index: 0)]
        XCTAssertTrue(
            historyRowButton.waitForExistence(timeout: 10),
            "履歴項目が復元操作として表示されませんでした"
        )
        historyRowButton.tap()

        XCTAssertTrue(
            UITestSupport.waitForDisappearance(searchField),
            "本文が空の状態では確認なしで履歴復元できませんでした"
        )
        let restoredFirstRow = relaunchedApp.descendants(matching: .any)[UITestID.segmentRow(index: 0)]
        XCTAssertTrue(
            restoredFirstRow.waitForExistence(timeout: 5),
            "履歴復元後のセグメント表示が見つかりません"
        )
        XCTAssertEqual(
            restoredFirstRow.textFields.firstMatch.value as? String,
            UITestFixtureText.firstSegment,
            "履歴の本文が復元されていません"
        )
    }
}
