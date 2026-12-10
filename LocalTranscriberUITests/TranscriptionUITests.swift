import XCTest

/// 音声ファイル選択から文字起こし完了までの UI 経路を検証する。
/// feature-map: import-file / transcription
final class TranscriptionUITests: XCTestCase {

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

    func testTranscriptionCompletesAndShowsSegmentedResult() {
        let app = trackLaunch(scenario: UITestScenarioName.transcriptionSuccess)

        UITestSupport.selectFixtureAndStartTranscription(in: app)
        _ = UITestSupport.waitForSegmentPlaybackView(in: app)

        // 3 つのセグメント行が表示され、先頭行に fixture の本文が入っている
        let firstRow = app.descendants(matching: .any)[UITestID.segmentRow(index: 0)]
        XCTAssertTrue(firstRow.waitForExistence(timeout: 5), "先頭セグメント行が見つかりません")
        let secondRow = app.descendants(matching: .any)[UITestID.segmentRow(index: 1)]
        XCTAssertTrue(secondRow.exists, "2 行目のセグメント行が見つかりません")
        let thirdRow = app.descendants(matching: .any)[UITestID.segmentRow(index: 2)]
        XCTAssertTrue(thirdRow.exists, "3 行目のセグメント行が見つかりません")

        let firstTextField = firstRow.textFields.firstMatch
        XCTAssertEqual(
            firstTextField.value as? String,
            UITestFixtureText.firstSegment,
            "先頭セグメントの本文が fixture と一致しません"
        )

        // 完了後はエクスポートが有効になる
        let exportMenu = app.descendants(matching: .any)[UITestID.exportMenu]
        XCTAssertTrue(exportMenu.exists, "エクスポートメニューが見つかりません")
        XCTAssertTrue(exportMenu.isEnabled, "完了後もエクスポートメニューが無効のままです")
    }

    func testCancelDuringTranscriptionReturnsToIdle() {
        let app = trackLaunch(scenario: UITestScenarioName.transcriptionStall)

        UITestSupport.selectFixtureAndStartTranscription(in: app)

        // 進行中はキャンセルボタンが現れる
        let cancelButton = app.buttons[UITestID.statusBarCancelButton]
        XCTAssertTrue(
            cancelButton.waitForExistence(timeout: 10),
            "進行中のキャンセルボタンが見つかりません"
        )
        cancelButton.tap()

        // キャンセル後はキャンセルボタンが消え、開始ボタンが再び有効になる
        XCTAssertTrue(
            UITestSupport.waitForDisappearance(cancelButton),
            "キャンセル後もキャンセルボタンが残っています"
        )
        let startButton = app.buttons[UITestID.startTranscriptionButton]
        XCTAssertTrue(
            UITestSupport.waitForEnabled(startButton),
            "キャンセル後に開始ボタンが再有効化されませんでした"
        )

        // 未完了のため結果は表示されず、エクスポートは無効のまま
        let exportMenu = app.descendants(matching: .any)[UITestID.exportMenu]
        XCTAssertFalse(exportMenu.isEnabled, "未完了なのにエクスポートが有効になっています")
    }
}
