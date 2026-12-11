import XCTest

/// UI テスト共通の識別子。アプリ側の LocalTranscriber/Presentation/AccessibilityID.swift と
/// 値を一致させること（UI テストターゲットはアプリコードを import できないため二重定義になる）。
enum UITestID {
    static let emptyState = "main.emptyState"
    static let historyButton = "main.historyButton"
    static let settingsButton = "main.settingsButton"
    static let exportMenu = "main.exportMenu"
    static let startTranscriptionButton = "main.startTranscriptionButton"
    static let dropZone = "dropZone.container"
    static let openFileButton = "dropZone.openFileButton"
    static let settingsCloseButton = "settings.closeButton"
    static let settingsFooterCloseButton = "settings.footerCloseButton"
    static let transcriptTextEditor = "transcript.textEditor"
    static let transcriptResultText = "transcript.resultText"
    static let displayModePicker = "transcript.displayModePicker"
    static let copyButton = "transcript.copyButton"
    static let segmentPlaybackContainer = "transcript.segments"
    static let segmentPauseResumeButton = "transcript.segmentPauseResumeButton"
    static let statusBarCancelButton = "statusBar.cancelButton"
    static let toast = "toast.container"
    static let historySearchField = "history.searchField"
    static let historyList = "history.list"
    static let historyCloseButton = "history.closeButton"
    static let recoveryRestoreButton = "recovery.restoreButton"
    static let recoveryDiscardButton = "recovery.discardButton"

    static func historyRestoreButton(index: Int) -> String {
        "history.restoreButton.\(index)"
    }

    static func segmentRow(index: Int) -> String {
        "transcript.segmentRow.\(index)"
    }
}

enum UITestScenarioName {
    static let transcriptionSuccess = "transcriptionSuccess"
    static let transcriptionStall = "transcriptionStall"
    static let crashRecovery = "crashRecovery"
}

/// ハーネス側の fixture と一致させた期待値。検証の独立性を保つためアプリ側は参照せずここに保持する。
enum UITestFixtureText {
    static let firstSegment = "こんにちは、これはテスト音声です。"
    static let secondSegment = "文字起こしの結果が表示されています。"
    static let thirdSegment = "セグメントをタップすると再生できます。"
    static let fullText = [firstSegment, secondSegment, thirdSegment].joined(separator: "\n")
    static let audioFileName = "uitest-fixture.wav"
}

enum UITestSupport {
    /// 更新確認を無効化し、実データから隔離した UI テスト専用 root でアプリを起動する。
    /// resetState 時は起動時に設定・履歴・音声コピーがクリアされ、テスト間が独立する。
    static func launch(scenario: String? = nil, resetState: Bool = true) -> XCUIApplication {
        let app = XCUIApplication()
        var arguments = ["-updateCheckEnabled", "NO", "-AppleLanguages", "(ja)", "-uiTestDataRoot", "YES"]
        if let scenario {
            arguments += ["-uiTestScenario", scenario]
        }
        if resetState {
            arguments += ["-uiTestResetState", "YES"]
        }
        app.launchArguments = arguments
        app.launch()
        app.activate()
        // macOS 側でアプリだけ前面化し WindowGroup の初期ウィンドウが作られないことがある。
        // SwiftUI のメニュー項目には accessibilityIdentifier を付けられないため、ここだけタイトルで開く。
        if !app.windows.firstMatch.waitForExistence(timeout: 2) {
            app.menuItems["新規Transnoteウインドウ"].click()
        }
        return app
    }

    /// sandboxed アプリが UI テスト用に使う Application Support ディレクトリ。
    /// テスト runner 自体も container 化されるため、NSHomeDirectory ではなく passwd 由来の実 home を使う。
    static var isolatedApplicationSupportDirectory: URL {
        let homePath: String
        if let passwd = getpwuid(getuid()), let home = passwd.pointee.pw_dir {
            homePath = String(cString: home)
        } else {
            homePath = NSHomeDirectory()
        }
        let path = (homePath as NSString).appendingPathComponent(
            "Library/Containers/com.transnote.LocalTranscriber/Data/Library/Application Support/LocalTranscriberUITest"
        )
        return URL(fileURLWithPath: path, isDirectory: true)
    }

    /// sandboxed アプリが UI テスト用に使う Exports ディレクトリ。
    static var isolatedExportsDirectory: URL {
        isolatedApplicationSupportDirectory.appendingPathComponent("Exports", isDirectory: true)
    }

    /// アプリを確実に終了させる。macOS では terminate() 後も状態反映が遅れ、
    /// 直後の再 launch が "Running Background" への activate 失敗で落ちることがあるため、
    /// wait(for:) に加えて固定の猶予を置く。
    static func terminateAndWait(_ app: XCUIApplication) {
        app.terminate()
        _ = app.wait(for: .notRunning, timeout: 10)
        usleep(2_000_000)
    }

    /// ⌘Q で正常終了させる。applicationWillTerminate 経路を検証する場合に使う。
    @discardableResult
    static func quitAndWait(_ app: XCUIApplication) -> Bool {
        app.typeKey("q", modifierFlags: [.command])
        let didQuit = app.wait(for: .notRunning, timeout: 10)
        usleep(2_000_000)
        return didQuit
    }

    static func waitForEnabled(_ element: XCUIElement, timeout: TimeInterval = 15) -> Bool {
        let predicate = NSPredicate(format: "enabled == true")
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    static func waitForDisappearance(_ element: XCUIElement, timeout: TimeInterval = 10) -> Bool {
        let predicate = NSPredicate(format: "exists == false")
        let expectation = XCTNSPredicateExpectation(predicate: predicate, object: element)
        return XCTWaiter.wait(for: [expectation], timeout: timeout) == .completed
    }

    /// fixture の自動選択が完了し文字起こしを開始できる状態まで待ち、開始ボタンを押す。
    static func selectFixtureAndStartTranscription(
        in app: XCUIApplication,
        file: StaticString = #filePath,
        line: UInt = #line
    ) {
        let startButton = app.buttons[UITestID.startTranscriptionButton]
        XCTAssertTrue(
            startButton.waitForExistence(timeout: 15),
            "文字起こし開始ボタンが見つかりません",
            file: file,
            line: line
        )
        XCTAssertTrue(
            waitForEnabled(startButton),
            "fixture の選択とモデル準備が完了せず、開始ボタンが有効になりませんでした",
            file: file,
            line: line
        )
        startButton.tap()
    }

    /// 文字起こしが完了しセグメント表示へ切り替わるまで待つ。
    static func waitForSegmentPlaybackView(
        in app: XCUIApplication,
        timeout: TimeInterval = 20,
        file: StaticString = #filePath,
        line: UInt = #line
    ) -> XCUIElement {
        let container = app.descendants(matching: .any)[UITestID.segmentPlaybackContainer]
        XCTAssertTrue(
            container.waitForExistence(timeout: timeout),
            "文字起こし完了後のセグメント表示が現れませんでした",
            file: file,
            line: line
        )
        return container
    }

    /// シナリオ transcriptionSuccess で起動し、文字起こし完了まで進める共通セットアップ。
    static func launchAndCompleteTranscription() -> XCUIApplication {
        let app = launch(scenario: UITestScenarioName.transcriptionSuccess)
        selectFixtureAndStartTranscription(in: app)
        _ = waitForSegmentPlaybackView(in: app)
        return app
    }
}
