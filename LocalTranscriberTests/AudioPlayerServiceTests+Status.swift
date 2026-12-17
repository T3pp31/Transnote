import Combine
import XCTest

@testable import LocalTranscriber

extension AudioPlayerServiceTests {
    func testFailedStatusFromStaleItemDoesNotFinishCurrentPlayback() async throws {
        let staleURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("broken-\(UUID().uuidString).wav")
        try Data("not an audio file".utf8).write(to: staleURL)
        let currentURL = try Self.makeSilentWAV(duration: 3.0)
        defer {
            try? FileManager.default.removeItem(at: staleURL)
            try? FileManager.default.removeItem(at: currentURL)
        }

        service.load(url: staleURL)
        service.playSegment(start: 0, end: 3.0)
        let staleItem = try XCTUnwrap(service.currentItemForTesting)
        let staleGeneration = service.playbackGenerationForTesting

        let failed = await waitUntil(timeout: 3.0) { staleItem.status == .failed }
        XCTAssertTrue(failed, "旧 item が .failed になること")

        var currentFinishCount = 0
        service.load(url: currentURL)
        service.playSegment(start: 0, end: 3.0) {
            currentFinishCount += 1
        }
        let currentGeneration = service.playbackGenerationForTesting
        XCTAssertNotEqual(staleGeneration, currentGeneration, "注入する旧世代は現在世代と異なること")

        // 新しい item の準備完了前に、旧 item の .failed 通知が遅れて届く。
        service.handlePlayerItemStatusChange(staleItem, generation: staleGeneration)
        // 世代が一致していても、旧 item の通知は item の同一性判定で無視されること。
        service.handlePlayerItemStatusChange(staleItem, generation: currentGeneration)

        let started = await waitUntil(timeout: 3.0) {
            self.service.isPlaying && self.service.hasActiveTimeObserver
        }
        XCTAssertTrue(started, "古い item の失敗通知で新しい再生の開始が妨げられないこと")
        XCTAssertEqual(currentFinishCount, 0, "現在の再生は終了しないこと")
    }

    func testFailedStatusOfCurrentItemFinishesPlayback() async throws {
        let brokenURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("broken-\(UUID().uuidString).wav")
        try Data("not an audio file".utf8).write(to: brokenURL)
        defer { try? FileManager.default.removeItem(at: brokenURL) }

        var finishCount = 0
        service.load(url: brokenURL)
        service.playSegment(start: 0, end: 1.0) {
            finishCount += 1
        }

        let finished = await waitUntil(timeout: 3.0) { finishCount == 1 }
        XCTAssertTrue(finished, "現在の item の失敗では完了コールバックが呼ばれること")
        XCTAssertFalse(service.isPlaying)
        XCTAssertFalse(service.hasActiveTimeObserver)
    }

    func testDependencyInitWiresPlaybackTimeUpdateCallback() async {
        let viewModel = makeTestMainWindowViewModel(
            fileAccess: SecurityScopedFileAccess(),
            settings: AppSettings(),
            audioPlayer: service
        )

        XCTAssertNotNil(service.onPlaybackTimeUpdate, "依存注入経路でも再生位置コールバックを設定すること")

        service.onPlaybackTimeUpdate?(0, 10)

        let updated = await waitUntil(timeout: 2.0) {
            viewModel.playbackPositionText == "00:10"
        }
        XCTAssertTrue(updated, "再生位置コールバックで playbackPositionText が更新されること")
    }

    func testPlaybackPositionUpdatesPublishOnlyWhenDisplayedSecondChanges() {
        let viewModel = makeTestMainWindowViewModel(
            fileAccess: SecurityScopedFileAccess(),
            settings: AppSettings(),
            audioPlayer: service
        )

        viewModel.updatePlaybackPosition(current: 0, duration: 10)
        XCTAssertEqual(viewModel.playbackPositionText, "00:10")

        var changeCount = 0
        let cancellable = viewModel.objectWillChange.sink { _ in changeCount += 1 }
        defer { cancellable.cancel() }

        for step in 1...9 {
            viewModel.updatePlaybackPosition(current: Double(step) * 0.05, duration: 10)
        }
        XCTAssertEqual(changeCount, 0, "表示上の残り秒数が変わらない更新では再描画を通知しないこと")
        XCTAssertEqual(viewModel.playbackPositionText, "00:10")

        viewModel.updatePlaybackPosition(current: 0.55, duration: 10)
        XCTAssertEqual(changeCount, 1, "残り秒数が変わったときだけ通知すること")
        XCTAssertEqual(viewModel.playbackPositionText, "00:09")
    }

    func testPlaybackRemainingTimeRoundsAndClampsAtBoundaries() {
        let viewModel = makeTestMainWindowViewModel(
            fileAccess: SecurityScopedFileAccess(),
            settings: AppSettings(),
            audioPlayer: service
        )

        viewModel.updatePlaybackPosition(current: 0.4, duration: 60)
        XCTAssertEqual(viewModel.playbackPositionText, "01:00")

        viewModel.updatePlaybackPosition(current: 0.6, duration: 60)
        XCTAssertEqual(viewModel.playbackPositionText, "00:59")

        viewModel.updatePlaybackPosition(current: 59.6, duration: 60)
        XCTAssertEqual(viewModel.playbackPositionText, "00:00")

        viewModel.updatePlaybackPosition(current: 61, duration: 60)
        XCTAssertEqual(viewModel.playbackPositionText, "00:00")

        viewModel.updatePlaybackPosition(current: 1, duration: 0)
        XCTAssertEqual(viewModel.playbackPositionText, "00:00")
    }

    func testOnSegmentFinishedCallbackFires() async throws {
        var finished = false

        service.load(url: tempAudioURL)
        service.playSegment(start: 0.0, end: 0.05) {
            finished = true
        }

        _ = await waitUntil(timeout: 3.0) {
            finished
        }

        XCTAssertTrue(finished)
        XCTAssertFalse(service.isPlaying)
        XCTAssertFalse(service.hasActiveTimeObserver)
    }

    func testStatusChangeIgnoresStalePendingGeneration() async throws {
        let wavURL = try Self.makeSilentWAV(duration: 1.0)
        defer { try? FileManager.default.removeItem(at: wavURL) }
        XCTAssertTrue(FileManager.default.fileExists(atPath: wavURL.path))

        // 1) load -> playSegment -> stop を直後に実行し、遅延コールバックの実行機会を与えても
        //    isPlaying / hasActiveTimeObserver / loadedURL が戻らないこと。
        service.load(url: wavURL)
        let stoppedItem = try XCTUnwrap(service.currentItemForTesting)
        service.playSegment(start: 0, end: 0.5)
        let stoppedGeneration = service.playbackGenerationForTesting
        service.stop()

        let resumedAfterStop = await waitUntil(timeout: 0.3) {
            self.service.isPlaying || self.service.hasActiveTimeObserver || self.service.loadedURL != nil
        }
        XCTAssertFalse(resumedAfterStop, "stop 後の遅延ステータス通知で再生が開始されてはならない")
        XCTAssertFalse(service.isPlaying)
        XCTAssertFalse(service.hasActiveTimeObserver)
        XCTAssertNil(service.loadedURL)

        // 2) pause() で player/currentItem を維持したまま generation を進めた後、
        //    実データを持つ WAV が readyToPlay になっても古い generation 通知が無視されること。
        let pausedService = AudioPlayerService()
        defer { pausedService.stop() }
        pausedService.load(url: wavURL)
        let pausedItem = try XCTUnwrap(pausedService.currentItemForTesting)
        pausedService.playSegment(start: 0, end: 0.5)
        let pausedSegmentGeneration = pausedService.playbackGenerationForTesting
        pausedService.pause()

        let pausedItemReady = await waitUntil(timeout: 3.0) {
            pausedItem.status == .readyToPlay
        }
        XCTAssertTrue(pausedItemReady, "実データを持つ WAV が readyToPlay になること")

        // playSegment 時点の世代を持つ遅延ステータス通知を明示的に注入する。
        // 採番規則に依存しないよう、注入値が pause() 後の現在世代と異なることを先に確認する。
        XCTAssertNotEqual(
            pausedSegmentGeneration,
            pausedService.playbackGenerationForTesting,
            "注入する世代は pause() 後の現在世代と異なること"
        )
        pausedService.handlePlayerItemStatusChange(pausedItem, generation: pausedSegmentGeneration)
        // stop 側の旧 item 通知も無視されることを確認する。
        XCTAssertNotEqual(
            stoppedGeneration,
            service.playbackGenerationForTesting,
            "注入する世代は stop() 後の現在世代と異なること"
        )
        service.handlePlayerItemStatusChange(stoppedItem, generation: stoppedGeneration)

        let resumedAfterStaleStatus = await waitUntil(timeout: 0.3) {
            pausedService.isPlaying
                || pausedService.hasActiveTimeObserver
                || self.service.isPlaying
                || self.service.hasActiveTimeObserver
        }
        XCTAssertFalse(resumedAfterStaleStatus, "古い generation のステータス通知で再生が開始されてはならない")
        XCTAssertFalse(pausedService.isPlaying)
        XCTAssertFalse(pausedService.hasActiveTimeObserver)
        XCTAssertEqual(pausedService.loadedURL, wavURL)
        XCTAssertFalse(service.isPlaying)
        XCTAssertNil(service.loadedURL)

        // 3) 同じ WAV フィクスチャで通常再生が成立することを確認し、空振りテストを防ぐ。
        service.load(url: wavURL)
        service.playSegment(start: 0, end: 0.5)
        let started = await waitUntil(timeout: 3.0) {
            self.service.isPlaying && self.service.hasActiveTimeObserver
        }
        XCTAssertTrue(started, "同一の WAV フィクスチャで再生開始と timeObserver 登録が成立すること")
        service.stop()
        XCTAssertFalse(service.isPlaying)
        XCTAssertFalse(service.hasActiveTimeObserver)
        XCTAssertNil(service.loadedURL)
    }
}
