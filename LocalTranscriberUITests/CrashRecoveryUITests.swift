import XCTest

/// クラッシュ復旧アラートの UI 経路を検証する。
/// crashRecovery シナリオでは起動時に復旧用データが仕込まれる。
/// feature-map: crash-recovery
final class CrashRecoveryUITests: XCTestCase {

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

    func testRecoveryAlertRestoresTranscript() {
        let app = trackLaunch(scenario: UITestScenarioName.crashRecovery)

        // 復旧アラートが表示され、「復元」で結果がセグメント表示に載る
        // macOS の alert ボタンは SwiftUI の accessibilityIdentifier が適用されず、
        // システム生成の action-button-N（宣言順）が使われる
        let restoreButton = app.buttons["action-button-1"]
        XCTAssertTrue(
            restoreButton.waitForExistence(timeout: 10),
            "クラッシュ復旧アラートが表示されませんでした"
        )
        restoreButton.tap()

        _ = UITestSupport.waitForSegmentPlaybackView(in: app, timeout: 10)

        let firstRow = app.descendants(matching: .any)[UITestID.segmentRow(index: 0)]
        XCTAssertTrue(firstRow.waitForExistence(timeout: 5))
        let textField = firstRow.textFields.firstMatch
        XCTAssertEqual(
            textField.value as? String,
            UITestFixtureText.firstSegment,
            "復元されたセグメント本文が一致しません"
        )
    }

    func testRecoveryAlertDiscardLeavesEmptyState() {
        let app = trackLaunch(scenario: UITestScenarioName.crashRecovery)

        let discardButton = app.buttons["action-button-2"]
        XCTAssertTrue(
            discardButton.waitForExistence(timeout: 10),
            "クラッシュ復旧アラートが表示されませんでした"
        )
        discardButton.tap()

        // 破棄後は結果が復元されず、セグメント表示は現れない
        let container = app.descendants(matching: .any)[UITestID.segmentPlaybackContainer]
        XCTAssertFalse(container.exists, "破棄したのに結果が復元されています")
    }
}
