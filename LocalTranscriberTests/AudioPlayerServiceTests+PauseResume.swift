import Combine
import XCTest

@testable import LocalTranscriber

extension AudioPlayerServiceTests {
    func testPauseResumePreservesSegmentFinishedCallback() async throws {
        var finishCount = 0
        service.load(url: tempAudioURL)
        service.playSegment(start: 0.0, end: 1.0) {
            finishCount += 1
        }

        let started = await waitUntil(timeout: 2.0) {
            self.service.isPlaying
                && self.service.hasActiveTimeObserver
                && self.service.currentPlaybackTime > 0
        }
        XCTAssertTrue(started, "一時停止前に再生が開始されていること")

        service.pause()
        service.pause()
        XCTAssertFalse(service.isPlaying)
        XCTAssertTrue(service.hasActiveTimeObserver)

        // セグメント長より長く待っても、一時停止中には完了しないこと。
        try await Task.sleep(nanoseconds: 1_100_000_000)
        XCTAssertEqual(finishCount, 0)
        XCTAssertFalse(service.isPlaying)

        service.resume()
        XCTAssertTrue(service.isPlaying)
        XCTAssertTrue(service.hasActiveTimeObserver)

        let completed = await waitUntil(timeout: 3.0) {
            finishCount > 0
        }
        XCTAssertTrue(completed, "再開後の終端で完了コールバックを呼ぶこと")
        XCTAssertEqual(finishCount, 1)
        XCTAssertFalse(service.isPlaying)
        XCTAssertFalse(service.hasActiveTimeObserver)

        try await Task.sleep(nanoseconds: 150_000_000)
        XCTAssertEqual(finishCount, 1, "完了コールバックは一度だけ呼ぶこと")
    }

    func testPauseBeforePlaybackStartsCancelsPendingStart() async throws {
        var finished = false
        service.load(url: tempAudioURL)
        service.playSegment(start: 0.0, end: 0.2) {
            finished = true
        }
        // ステータス監視や seek 完了の Task が実行される前に一時停止する。
        service.pause()

        let playbackStartedOrFinished = await waitUntil(timeout: 2.0) {
            self.service.isPlaying || self.service.hasActiveTimeObserver || finished
        }
        XCTAssertFalse(playbackStartedOrFinished, "一時停止後に保留中の再生を開始しないこと")
        XCTAssertFalse(service.isPlaying)
        XCTAssertFalse(service.hasActiveTimeObserver)
        XCTAssertFalse(finished)
    }

    func testPauseBeforePlaybackStartsThenResumeFiresSegmentFinishedCallback() async throws {
        var finishCount = 0
        service.load(url: tempAudioURL)
        service.playSegment(start: 0.0, end: 0.25) {
            finishCount += 1
        }
        // 開始完了前に一時停止する。
        service.pause()

        let startedWhilePaused = await waitUntil(timeout: 0.3) {
            self.service.isPlaying || self.service.hasActiveTimeObserver || finishCount > 0
        }
        XCTAssertFalse(startedWhilePaused, "一時停止中は開始も完了もしないこと")

        // 再開すると seek と timeObserver 登録が行われ、終端で完了コールバックが発火すること。
        service.resume()

        let completed = await waitUntil(timeout: 3.0) {
            finishCount > 0
        }
        XCTAssertTrue(completed, "開始前の一時停止から再開した場合も完了コールバックが呼ばれること")
        XCTAssertEqual(finishCount, 1)
        XCTAssertFalse(service.isPlaying)
        XCTAssertFalse(service.hasActiveTimeObserver)
    }

    func testResumeAfterSegmentFinishedDoesNotRestartPlayback() async throws {
        var finishCount = 0
        service.load(url: tempAudioURL)
        service.playSegment(start: 0.0, end: 0.05) {
            finishCount += 1
        }

        let completed = await waitUntil(timeout: 3.0) {
            finishCount == 1
        }
        XCTAssertTrue(completed)
        XCTAssertFalse(service.isPlaying)
        XCTAssertFalse(service.hasActiveTimeObserver)

        service.resume()
        XCTAssertFalse(service.isPlaying, "セグメント終了後の resume() で再生を再開してはならない")
        XCTAssertFalse(service.hasActiveTimeObserver)
    }

    func testPauseResumeAtEndOfAudioFiresFinishedCallback() async throws {
        let shortURL = try Self.makeSilentWAV(duration: 0.3)
        defer { try? FileManager.default.removeItem(at: shortURL) }

        var finishCount = 0
        service.load(url: shortURL)
        // セグメント終端が音声末尾以上の場合でも、EOF 通知で完了コールバックが発火すること。
        service.playSegment(start: 0.0, end: 0.5) {
            finishCount += 1
        }

        let started = await waitUntil(timeout: 2.0) {
            self.service.isPlaying && self.service.hasActiveTimeObserver
        }
        XCTAssertTrue(started)

        service.pause()
        XCTAssertFalse(service.isPlaying)
        service.resume()

        let completed = await waitUntil(timeout: 3.0) {
            finishCount == 1
        }
        XCTAssertTrue(completed, "音声末尾に到達した場合も完了コールバックが呼ばれること")
        XCTAssertEqual(finishCount, 1)
        XCTAssertFalse(service.isPlaying)
        XCTAssertFalse(service.hasActiveTimeObserver)
    }

    func testViewModelPauseResumeClearsPlayingAndPausedStateOnFinish() async throws {
        let viewModel = makeTestMainWindowViewModel(
            fileAccess: SecurityScopedFileAccess(),
            settings: AppSettings(),
            audioPlayer: service
        )
        viewModel.selectedFile = AudioFileInfo(
            url: tempAudioURL,
            fileName: tempAudioURL.lastPathComponent,
            fileExtension: "wav",
            fileSizeBytes: 128
        )
        let segment = TranscriptSegment(startTime: 0.0, endTime: 0.3, text: "hello")

        viewModel.playSegment(segment)
        XCTAssertEqual(viewModel.playingSegmentID, segment.id)
        XCTAssertFalse(viewModel.isSegmentPaused)

        viewModel.pausePlayback()
        XCTAssertTrue(viewModel.isSegmentPaused)

        viewModel.resumePlayback()
        XCTAssertFalse(viewModel.isSegmentPaused)

        let cleared = await waitUntil(timeout: 3.0) {
            viewModel.playingSegmentID == nil
        }
        XCTAssertTrue(cleared, "一時停止・再開後の終了で playingSegmentID が解除されること")
        XCTAssertFalse(viewModel.isSegmentPaused)
        XCTAssertEqual(viewModel.playbackPositionText, "")
    }
}
