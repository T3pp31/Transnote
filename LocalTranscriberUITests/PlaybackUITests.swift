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
        let pauseButton = firstRow.buttons[UITestID.segmentPauseResumeButton]
        XCTAssertTrue(
            pauseButton.waitForExistence(timeout: 5),
            "再生中の一時停止ボタンが現れませんでした"
        )

        // 一時停止しても再生セッションは継続し、ボタンは再開状態で残る
        pauseButton.tap()
        XCTAssertTrue(
            pauseButton.waitForExistence(timeout: 5),
            "一時停止後にボタンが消えてしまいました"
        )
    }

    func testPlaybackDoesNotStartBeforeTranscription() {
        let app = trackLaunch(scenario: UITestScenarioName.transcriptionSuccess)

        // 文字起こし前はセグメント表示が存在しない
        let container = app.descendants(matching: .any)[UITestID.segmentPlaybackContainer]
        XCTAssertFalse(container.exists, "文字起こし前にセグメント表示が存在しています")
    }
}
