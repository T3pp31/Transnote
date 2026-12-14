import Combine
import XCTest

@testable import LocalTranscriber

@MainActor
final class UpdateCheckViewModelTests: XCTestCase {
    func testCheckOnLaunchCanRunAfterInitiallyDisabled() async {
        let settings = StubAppSettings(updateCheckEnabled: false)
        let checker = StubUpdateChecker(offer: makeOffer())
        let systemActions = SpySystemActions()
        let viewModel = UpdateCheckViewModel(
            updateChecker: checker,
            settings: settings,
            systemActions: systemActions
        )

        // 無効時の複数回の呼び出しは、通信も起動時チェックの消費もしない。
        await assertNoCheck(checker) {
            viewModel.checkOnLaunch()
            viewModel.checkOnLaunch()
        }
        XCTAssertEqual(checker.callCount, 0)
        XCTAssertNil(viewModel.updateOffer)

        settings.updateCheckEnabled = true
        await waitForResult(from: viewModel) {
            viewModel.checkOnLaunch()
            viewModel.checkOnLaunch()
        }
        XCTAssertEqual(checker.callCount, 1)
        XCTAssertEqual(viewModel.updateOffer, checker.offer)

        // 実行済みなら、再表示や設定の無効化・再有効化でも繰り返さない。
        await assertNoCheck(checker) {
            viewModel.checkOnLaunch()
            settings.updateCheckEnabled = false
            viewModel.checkOnLaunch()
            settings.updateCheckEnabled = true
            viewModel.checkOnLaunch()
        }
        XCTAssertEqual(checker.callCount, 1)
        XCTAssertEqual(viewModel.updateOffer, checker.offer)
    }

    func testCheckOnLaunchRunsOnlyOnceEvenWhenNoOfferIsReturned() async {
        let settings = StubAppSettings(updateCheckEnabled: true)
        let checker = StubUpdateChecker(offer: nil)
        let systemActions = SpySystemActions()
        let viewModel = UpdateCheckViewModel(
            updateChecker: checker,
            settings: settings,
            systemActions: systemActions
        )

        await waitForResult(from: viewModel) {
            viewModel.checkOnLaunch()
            viewModel.checkOnLaunch()
        }
        XCTAssertEqual(checker.callCount, 1)
        XCTAssertNil(viewModel.updateOffer)

        await assertNoCheck(checker) {
            viewModel.checkOnLaunch()
        }
        XCTAssertEqual(checker.callCount, 1)
    }

    func testCheckNowCanRunRepeatedlyWhileAutomaticChecksAreDisabled() async {
        let settings = StubAppSettings(updateCheckEnabled: false)
        let checker = StubUpdateChecker(offer: makeOffer())
        let systemActions = SpySystemActions()
        let viewModel = UpdateCheckViewModel(
            updateChecker: checker,
            settings: settings,
            systemActions: systemActions
        )

        viewModel.checkOnLaunch()
        for expectedCount in 1...2 {
            await waitForResult(from: viewModel) {
                viewModel.checkNow()
            }
            XCTAssertEqual(checker.callCount, expectedCount)
            XCTAssertEqual(viewModel.updateOffer, checker.offer)
        }
    }

    func testOpenDownloadPageOpensURLAndDismissesOffer() async {
        let settings = StubAppSettings(updateCheckEnabled: true)
        let offer = makeOffer()
        let checker = StubUpdateChecker(offer: offer)
        let systemActions = SpySystemActions()
        let viewModel = UpdateCheckViewModel(
            updateChecker: checker,
            settings: settings,
            systemActions: systemActions
        )

        await waitForResult(from: viewModel) {
            viewModel.checkNow()
        }
        viewModel.openDownloadPage()

        XCTAssertEqual(systemActions.openedURLs, [offer.downloadURL])
        XCTAssertNil(viewModel.updateOffer)
    }

    // Given: 先に開始した手動確認が通信中
    // When: checkNow を連続実行し、古い確認が新しい確認より後に完了する
    // Then: 古い確認はキャンセルされ、後着した古い結果は最新の結果を上書きしない
    func testCheckNowCancelsInFlightCheckAndIgnoresLateStaleResult() async throws {
        let staleOffer = makeOffer(latestVersion: "0.2.0")
        let latestOffer = makeOffer(latestVersion: "0.3.0")
        let gates = [AsyncGate(), AsyncGate()]
        let started = makeStartedExpectations(count: 2)
        let checker = GatedUpdateChecker(results: [staleOffer, latestOffer], gates: gates, started: started)
        let viewModel = UpdateCheckViewModel(
            updateChecker: checker,
            settings: StubAppSettings(updateCheckEnabled: true),
            systemActions: SpySystemActions()
        )

        viewModel.checkNow()
        let staleCheck = try XCTUnwrap(viewModel.checkTask)
        await fulfillment(of: [started[0]], timeout: 1)
        XCTAssertTrue(viewModel.isChecking)

        viewModel.checkNow()
        let latestCheck = try XCTUnwrap(viewModel.checkTask)
        XCTAssertTrue(staleCheck.isCancelled)
        XCTAssertFalse(latestCheck.isCancelled)
        await fulfillment(of: [started[1]], timeout: 1)
        XCTAssertTrue(viewModel.isChecking)

        gates[1].open()
        await latestCheck.value
        XCTAssertEqual(viewModel.updateOffer, latestOffer)
        XCTAssertFalse(viewModel.isChecking)
        XCTAssertNil(viewModel.checkTask)

        gates[0].open()
        await staleCheck.value
        XCTAssertEqual(viewModel.updateOffer, latestOffer)
        XCTAssertFalse(viewModel.isChecking)
        XCTAssertEqual(checker.callCount, 2)
        // キャンセルは更新確認の呼び出し先まで伝播し、通信を打ち切れる。
        XCTAssertEqual(checker.observedCancellation, [0: true, 1: false])
    }

    // Given: 起動時確認が通信中
    // When: メニューから checkNow し、キャンセルされた起動時確認が先に完了する
    // Then: 起動時確認の結果は反映されず、確認中状態は最新の確認が完了するまで維持される
    func testCheckNowCancelsLaunchCheckAndKeepsCheckingUntilLatestCompletes() async throws {
        let gates = [AsyncGate(), AsyncGate()]
        let started = makeStartedExpectations(count: 2)
        let checker = GatedUpdateChecker(results: [makeOffer(), nil], gates: gates, started: started)
        let viewModel = UpdateCheckViewModel(
            updateChecker: checker,
            settings: StubAppSettings(updateCheckEnabled: true),
            systemActions: SpySystemActions()
        )

        viewModel.checkOnLaunch()
        let launchCheck = try XCTUnwrap(viewModel.checkTask)
        await fulfillment(of: [started[0]], timeout: 1)

        viewModel.checkNow()
        let manualCheck = try XCTUnwrap(viewModel.checkTask)
        XCTAssertTrue(launchCheck.isCancelled)
        await fulfillment(of: [started[1]], timeout: 1)

        gates[0].open()
        await launchCheck.value
        XCTAssertNil(viewModel.updateOffer)
        XCTAssertTrue(viewModel.isChecking)

        gates[1].open()
        await manualCheck.value
        XCTAssertNil(viewModel.updateOffer)
        XCTAssertFalse(viewModel.isChecking)
        XCTAssertEqual(checker.observedCancellation, [0: true, 1: false])
    }

    // Given: 更新オファーを表示中に、再確認が通信中
    // When: オファーを却下した後に再確認が完了する
    // Then: 再確認はキャンセルされ、却下したオファーは再表示されない
    func testDismissCancelsInFlightCheckAndDoesNotRedisplayOffer() async throws {
        let offer = makeOffer()
        let (viewModel, checker, pendingCheck, gate) = try await makeViewModelWithPendingRecheck(
            offer: offer,
            systemActions: SpySystemActions()
        )

        viewModel.dismissUpdateOffer()
        XCTAssertTrue(pendingCheck.isCancelled)
        XCTAssertNil(viewModel.checkTask)
        XCTAssertFalse(viewModel.isChecking)
        XCTAssertNil(viewModel.updateOffer)

        gate.open()
        await pendingCheck.value
        XCTAssertNil(viewModel.updateOffer)
        XCTAssertFalse(viewModel.isChecking)
        XCTAssertEqual(checker.observedCancellation, [0: false, 1: true])
    }

    // Given: 更新オファーを表示中に、再確認が通信中
    // When: ダウンロードページを開いた後に再確認が完了する
    // Then: 再確認はキャンセルされ、遷移済みのオファーは再表示されない
    func testOpenDownloadPageCancelsInFlightCheckAndDoesNotRedisplayOffer() async throws {
        let offer = makeOffer()
        let systemActions = SpySystemActions()
        let (viewModel, checker, pendingCheck, gate) = try await makeViewModelWithPendingRecheck(
            offer: offer,
            systemActions: systemActions
        )

        viewModel.openDownloadPage()
        XCTAssertEqual(systemActions.openedURLs, [offer.downloadURL])
        XCTAssertTrue(pendingCheck.isCancelled)
        XCTAssertNil(viewModel.checkTask)
        XCTAssertFalse(viewModel.isChecking)
        XCTAssertNil(viewModel.updateOffer)

        gate.open()
        await pendingCheck.value
        XCTAssertNil(viewModel.updateOffer)
        XCTAssertFalse(viewModel.isChecking)
        XCTAssertEqual(checker.observedCancellation, [0: false, 1: true])
    }

    /// 1 回目の確認でオファーを表示し、同じオファーを返す 2 回目の確認を通信中のまま止めた状態を作る。
    private func makeViewModelWithPendingRecheck(
        offer: UpdateOffer,
        systemActions: SpySystemActions
    ) async throws -> (UpdateCheckViewModel, GatedUpdateChecker, Task<Void, Never>, AsyncGate) {
        let gates = [AsyncGate(), AsyncGate()]
        let started = makeStartedExpectations(count: 2)
        let checker = GatedUpdateChecker(results: [offer, offer], gates: gates, started: started)
        let viewModel = UpdateCheckViewModel(
            updateChecker: checker,
            settings: StubAppSettings(updateCheckEnabled: true),
            systemActions: systemActions
        )

        gates[0].open()
        viewModel.checkNow()
        await viewModel.checkTask?.value
        await fulfillment(of: [started[0]], timeout: 1)
        XCTAssertEqual(viewModel.updateOffer, offer)

        viewModel.checkNow()
        let pendingCheck = try XCTUnwrap(viewModel.checkTask)
        await fulfillment(of: [started[1]], timeout: 1)
        XCTAssertTrue(viewModel.isChecking)
        return (viewModel, checker, pendingCheck, gates[1])
    }

    private func makeStartedExpectations(count: Int) -> [XCTestExpectation] {
        (1...count).map { expectation(description: "\($0) 回目の更新確認が開始される") }
    }

    private func makeOffer(latestVersion: String = "0.2.0") -> UpdateOffer {
        UpdateOffer(
            latestVersion: latestVersion,
            currentVersion: "0.1.0",
            downloadURL: URL(string: "https://github.com/T3pp31/Transnote/releases/latest/download/Transnote.dmg")!,
            sha256URL: nil,
            releaseNotes: nil
        )
    }

    private func waitForResult(from viewModel: UpdateCheckViewModel, action: () -> Void) async {
        let received = expectation(description: "更新確認結果が反映される")
        let subscription = viewModel.$updateOffer.dropFirst().sink { _ in
            received.fulfill()
        }
        defer { subscription.cancel() }
        action()
        await fulfillment(of: [received], timeout: 1)
    }

    private func assertNoCheck(_ checker: StubUpdateChecker, action: () -> Void) async {
        let unexpectedCheck = expectation(description: "更新確認を実行しない")
        unexpectedCheck.isInverted = true
        checker.onCheck = { unexpectedCheck.fulfill() }
        defer { checker.onCheck = nil }
        action()
        await fulfillment(of: [unexpectedCheck], timeout: 0.1)
    }
}

@MainActor
private final class StubAppSettings: AppSettingsProviding {
    var selectedModelID = "base"
    var selectedLanguageID = "auto"
    @Published var updateCheckEnabled: Bool
    var defaultExportFormat: ExportFormat = .txt
    var vadEnabled = false
    let models: [ModelOption] = []
    let languages: [LanguageOption] = []
    let supportedExtensions: [String] = []
    var selectedModel: ModelOption? { nil }
    var selectedLanguage: LanguageOption? { nil }

    init(updateCheckEnabled: Bool) {
        self.updateCheckEnabled = updateCheckEnabled
    }

    func persist() {}
}

@MainActor
private final class StubUpdateChecker: UpdateChecking {
    let offer: UpdateOffer?
    private(set) var callCount = 0
    var onCheck: (() -> Void)?

    init(offer: UpdateOffer?) {
        self.offer = offer
    }

    func checkForUpdate() async -> UpdateOffer? {
        callCount += 1
        onCheck?()
        return offer
    }
}

/// 呼び出しごとにゲートで完了を止め、ゲート解放時点でのキャンセル状態を記録する更新確認スタブ。
@MainActor
private final class GatedUpdateChecker: UpdateChecking {
    private let results: [UpdateOffer?]
    private let gates: [AsyncGate]
    private let started: [XCTestExpectation]
    private(set) var callCount = 0
    /// 呼び出し順のインデックスごとに、ゲート解放後に観測した `Task.isCancelled`。
    private(set) var observedCancellation: [Int: Bool] = [:]

    init(results: [UpdateOffer?], gates: [AsyncGate], started: [XCTestExpectation]) {
        self.results = results
        self.gates = gates
        self.started = started
    }

    func checkForUpdate() async -> UpdateOffer? {
        let index = callCount
        callCount += 1
        started[index].fulfill()
        await gates[index].wait()
        observedCancellation[index] = Task.isCancelled
        return results[index]
    }
}
