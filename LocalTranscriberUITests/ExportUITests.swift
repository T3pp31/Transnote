import XCTest

/// エクスポート実行の UI 経路を検証する。
/// ハーネスでは save panel の代わりにアプリ管理の Exports ディレクトリへ実際に書き出す。
/// feature-map: transcript-export
final class ExportUITests: XCTestCase {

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

    func testExportShowsCompletionToast() throws {
        let app = trackLaunchAndComplete()

        let exportMenu = app.descendants(matching: .any)[UITestID.exportMenu]
        XCTAssertTrue(exportMenu.waitForExistence(timeout: 5))
        XCTAssertTrue(exportMenu.isEnabled, "完了後にエクスポートメニューが無効のままです")
        exportMenu.tap()

        // フォーマット名（TXT 等）はローカライズされない固有表現なので表示名で参照する
        let txtItem = app.menuItems["TXT"]
        XCTAssertTrue(
            txtItem.waitForExistence(timeout: 5),
            "エクスポートメニューに TXT 項目が見つかりません"
        )
        txtItem.tap()

        let toast = app.descendants(matching: .any)[UITestID.toast]
        XCTAssertTrue(
            toast.waitForExistence(timeout: 5),
            "エクスポート完了のトーストが表示されませんでした"
        )

        let exportedFileURL = UITestSupport.isolatedExportsDirectory
            .appendingPathComponent("uitest-fixture.txt")
        XCTAssertTrue(
            FileManager.default.fileExists(atPath: exportedFileURL.path),
            "エクスポート先に TXT ファイルが作成されていません"
        )
        let exportedContents = try String(contentsOf: exportedFileURL, encoding: .utf8)
        XCTAssertEqual(
            exportedContents,
            UITestFixtureText.fullText,
            "エクスポートされた TXT の内容が fixture の文字起こし結果と一致しません"
        )
    }

    func testExportMenuDisabledBeforeTranscription() {
        let app = trackLaunch(scenario: UITestScenarioName.transcriptionSuccess)

        let exportMenu = app.descendants(matching: .any)[UITestID.exportMenu]
        XCTAssertTrue(exportMenu.waitForExistence(timeout: 10))
        XCTAssertFalse(exportMenu.isEnabled, "文字起こし前にエクスポートメニューが有効になっています")
    }
}
