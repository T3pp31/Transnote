import XCTest

/// ハング調査用の一時デバッグテスト。要素の存在を個別に出力するだけで失敗しない。
final class AXTreeDebugTests: XCTestCase {
    private var launchedApp: XCUIApplication?

    override func tearDown() {
        if let app = launchedApp {
            UITestSupport.terminateAndWait(app)
        }
        launchedApp = nil
        super.tearDown()
    }

    func testInspectPickerAndRecoveryAlert() {
        // 1. picker の AX 構造
        let app = UITestSupport.launch(scenario: UITestScenarioName.transcriptionSuccess, resetState: true)
        launchedApp = app
        UITestSupport.selectFixtureAndStartTranscription(in: app)

        let exportMenu = app.menuButtons[UITestID.exportMenu]
        let deadline = Date().addingTimeInterval(20)
        while Date() < deadline {
            if exportMenu.exists && exportMenu.isEnabled { break }
            usleep(250_000)
        }

        let picker = app.descendants(matching: .any)[UITestID.displayModePicker]
        print("AXDEBUG picker exists=\(picker.exists) type=\(picker.elementType.rawValue)")
        print("AXDEBUG picker radioButtons count=\(picker.radioButtons.count)")
        print("AXDEBUG picker buttons count=\(picker.buttons.count)")
        print("AXDEBUG app radioButtons count=\(app.radioButtons.count)")
        for i in 0..<min(app.radioButtons.count, 5) {
            let rb = app.radioButtons.element(boundBy: i)
            print("AXDEBUG radioButton[\(i)] label=\(rb.label) id=\(rb.identifier)")
        }
        print("AXDEBUG picker frame=\(picker.frame)")
        print("AXDEBUG picker children staticTexts=\(picker.staticTexts.count)")
        for i in 0..<min(picker.staticTexts.count, 5) {
            print("AXDEBUG picker staticText[\(i)]=\(picker.staticTexts.element(boundBy: i).label)")
        }

        UITestSupport.terminateAndWait(app)
        launchedApp = nil

        // 2. crashRecovery のアラート構造
        let app2 = UITestSupport.launch(scenario: UITestScenarioName.crashRecovery, resetState: true)
        launchedApp = app2
        usleep(3_000_000)
        print("AXDEBUG2 windows count=\(app2.windows.count)")
        print("AXDEBUG2 sheets count=\(app2.sheets.count)")
        print("AXDEBUG2 dialogs count=\(app2.dialogs.count)")
        print("AXDEBUG2 restoreButton exists=\(app2.buttons[UITestID.recoveryRestoreButton].exists)")
        print("AXDEBUG2 sheet restoreButton exists=\(app2.sheets.buttons[UITestID.recoveryRestoreButton].exists)")
        print("AXDEBUG2 allButtons count=\(app2.buttons.count)")
        for i in 0..<min(app2.buttons.count, 12) {
            let b = app2.buttons.element(boundBy: i)
            print("AXDEBUG2 button[\(i)] label=\(b.label) id=\(b.identifier)")
        }
        print("AXDEBUG2 emptyState exists=\(app2.descendants(matching: .any)[UITestID.emptyState].exists)")
    }
}
