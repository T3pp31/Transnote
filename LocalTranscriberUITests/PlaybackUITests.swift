import XCTest

/// セグメントタップによる音声再生連動の UI 経路を検証する。
/// feature-map: transcript-playback
final class PlaybackUITests: XCTestCase {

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

    func testSegmentTapStartsPlaybackAndShowsPauseControl() {
        let app = trackLaunchAndComplete()

        // 先頭セグメント行の再生ボタンをタップする
        let firstRow = app.descendants(matching: .any)[UITestID.segmentRow(index: 0)]
        XCTAssertTrue(firstRow.waitForExistence(timeout: 5))
        let playButton = firstRow.buttons.firstMatch
        XCTAssertTrue(playButton.exists, "セグメント行の再生ボタンが見つかりません")
        playButton.tap()

        // 再生中は一時停止ボタンが現れる（セグメントは 4 秒あるので再生が先に終わらない）
        // ボタンは再生中1件だけなので、行経由ではなく直接参照する。行側の identifier は
        // 再生状態による SwiftUI 再描画で解決が不安定になることがある。
        let pauseButton = app.buttons[UITestID.segmentPauseResumeButton]
        XCTAssertTrue(
            pauseButton.waitForExistence(timeout: 5),
            "再生中の一時停止ボタンが現れませんでした"
        )

        // ラベル変化まで待ち、一時停止ボタンが再開ボタンへ状態遷移したことを確認する。
        let initialLabel = pauseButton.label
        pauseButton.tap()
        let labelDidChange = NSPredicate(format: "label != %@", initialLabel)
        let expectation = XCTNSPredicateExpectation(predicate: labelDidChange, object: pauseButton)
        XCTAssertEqual(
            XCTWaiter.wait(for: [expectation], timeout: 5),
            .completed,
            "一時停止後にボタンが再開状態へ変わりませんでした"
        )
    }

    func testPlaybackDoesNotStartBeforeTranscription() {
        let app = trackLaunch(scenario: UITestScenarioName.transcriptionSuccess)

        // fixture 選択とモデル準備が終わった安定状態でも、開始前は再生 UI が出ない。
        // インポート途中で terminate すると次の launch が不安定になるため、準備完了まで待つ。
        let startButton = app.buttons[UITestID.startTranscriptionButton]
        XCTAssertTrue(startButton.waitForExistence(timeout: 15), "文字起こし開始ボタンが見つかりません")
        XCTAssertTrue(UITestSupport.waitForEnabled(startButton), "fixture の準備が完了しませんでした")

        let container = app.descendants(matching: .any)[UITestID.segmentPlaybackContainer]
        XCTAssertFalse(container.exists, "文字起こし前にセグメント表示が存在しています")
    }
}
