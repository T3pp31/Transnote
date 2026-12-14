import Combine
import XCTest

@testable import LocalTranscriber

extension AudioPlayerServiceTests {
    func testLoadSetsLoadedURL() {
        service.load(url: tempAudioURL)
        XCTAssertEqual(service.loadedURL, tempAudioURL)
        XCTAssertFalse(service.isPlaying)
        XCTAssertFalse(service.hasActiveTimeObserver)
    }

    func testPlaySegmentSetsTimeObserver() async throws {
        service.load(url: tempAudioURL)
        service.playSegment(start: 0.0, end: 0.2)

        let observerAttached = await waitUntil(timeout: 2.0) {
            self.service.hasActiveTimeObserver
        }
        XCTAssertTrue(observerAttached)
    }

    func testPlaybackTimeUpdateFiresDuringActualPlaybackWithSegmentEndTime() async throws {
        var updates: [(current: TimeInterval, segmentEnd: TimeInterval)] = []
        service.onPlaybackTimeUpdate = { current, segmentEnd in
            updates.append((current, segmentEnd))
        }
        service.load(url: tempAudioURL)
        service.playSegment(start: 0.0, end: 2.0)

        let fired = await waitUntil(timeout: 2.0) {
            updates.contains { $0.current > 0 && $0.segmentEnd == 2.0 }
        }

        XCTAssertTrue(fired, "実再生中に現在位置とセグメント終端をコールバックへ渡すこと")
        service.stop()
    }

    func testViewModelPlaybackPositionUpdatesDuringActualPlayback() async throws {
        let viewModel = makeTestMainWindowViewModel(
            fileAccess: SecurityScopedFileAccess(),
            settings: AppSettings(),
            audioPlayer: service
        )
        viewModel.selectedFile = AudioFileInfo(
            url: tempAudioURL,
            fileName: tempAudioURL.lastPathComponent,
            fileExtension: tempAudioURL.pathExtension,
            fileSizeBytes: 64
        )
        let segment = TranscriptSegment(startTime: 0.0, endTime: 2.0, text: "test")

        viewModel.playSegment(segment)
        XCTAssertEqual(viewModel.playbackPositionText, "00:02")
        let updated = await waitUntil(timeout: 2.0) {
            viewModel.playbackPositionText != "00:02" && !viewModel.playbackPositionText.isEmpty
        }

        XCTAssertTrue(updated, "実再生中に playbackPositionText が初期値から更新されること")
        viewModel.stopPlayback()
    }

    func testStopClearsPlaybackState() async throws {
        var finished = false
        service.load(url: tempAudioURL)
        service.playSegment(start: 0.0, end: 0.2) {
            finished = true
        }

        let started = await waitUntil(timeout: 2.0) {
            self.service.hasActiveTimeObserver
        }
        XCTAssertTrue(started, "stop 前に再生が開始されていること")

        service.stop()

        XCTAssertFalse(service.isPlaying)
        XCTAssertFalse(service.hasActiveTimeObserver)
        XCTAssertNil(service.loadedURL)
        let finishedAfterStop = await waitUntil(timeout: 0.3) {
            finished
        }
        XCTAssertFalse(finishedAfterStop, "停止ではセグメント完了コールバックを呼ばないこと")
    }

    func testStopPlaybackClearsViewModelPlayingSegmentID() {
        let viewModel = makeTestMainWindowViewModel(
            fileAccess: SecurityScopedFileAccess(),
            settings: AppSettings(),
            audioPlayer: service
        )
        let segment = TranscriptSegment(startTime: 0.0, endTime: 0.5, text: "test")

        viewModel.playingSegmentID = segment.id
        viewModel.stopPlayback()

        XCTAssertNil(viewModel.playingSegmentID)
    }

    // セグメントを素早く2回連続でタップしても、後者のセグメントの再生が開始されること
    // （状態遷移 isPlaying / hasActiveTimeObserver で検証）
    func testConsecutivePlaySegmentStartsLatestSegment() async throws {
        service.load(url: tempAudioURL)
        service.playSegment(start: 0.0, end: 0.1)
        service.playSegment(start: 0.0, end: 2.0)

        let startedPlaying = await waitUntil(timeout: 2.0) {
            self.service.isPlaying
                && self.service.hasActiveTimeObserver
                && self.service.currentSegmentEndTime == 2.0
        }
        XCTAssertTrue(startedPlaying, "連続タップ後、後者のセグメントの再生が開始されること")

        service.stop()
        XCTAssertFalse(service.isPlaying)
        XCTAssertFalse(service.hasActiveTimeObserver)
    }

    // 連続で playSegment を呼んでも、finish コールバックが誤って早期に発火せず、
    // 後から呼んだセグメントの終了時にだけ発火すること
    func testConsecutivePlaySegmentFiresFinishCallbackOnlyForLatestSegment() async throws {
        var firstFinished = false
        var secondFinished = false

        service.load(url: tempAudioURL)
        service.playSegment(start: 0.0, end: 0.1) {
            firstFinished = true
        }
        service.playSegment(start: 0.0, end: 2.0) {
            secondFinished = true
        }

        // 後者のセグメントの再生が開始される（状態遷移で確認）
        _ = await waitUntil(timeout: 2.0) {
            self.service.isPlaying && self.service.hasActiveTimeObserver
        }

        // 後者のセグメント終端を迎える前に、完了コールバックが誤って発火していないこと
        try? await Task.sleep(nanoseconds: 200_000_000)
        XCTAssertFalse(firstFinished, "古いセグメントの完了コールバックは発火してはならない")
        XCTAssertFalse(secondFinished, "後者のセグメント終端前に完了コールバックが発火してはならない")

        // 後者のセグメントの終了時にだけ完了コールバックが発火し、再生状態がリセットされること
        let secondCompleted = await waitUntil(timeout: 3.0) {
            secondFinished
        }
        XCTAssertTrue(secondCompleted, "後者のセグメント終了時に完了コールバックが発火すること")
        XCTAssertFalse(firstFinished)
        XCTAssertFalse(service.isPlaying)
        XCTAssertFalse(service.hasActiveTimeObserver)
    }

    // 先行セグメントの seek 完了（finished=true）が後から届いても、後者のセグメントの開始位置・終了時刻・
    // 開始待ち状態を上書きしないこと。実 AVPlayer の seek 完了順序に依存せず、完了処理を同期的に注入して検証する。
    func testStaleSeekCompletionDoesNotOverrideLatestSegmentState() {
        service.load(url: tempAudioURL)
        service.playSegment(start: 0.5, end: 1.0)
        let staleGeneration = service.playbackGenerationForTesting
        service.playSegment(start: 2.0, end: 2.5)
        let currentGeneration = service.playbackGenerationForTesting
        XCTAssertNotEqual(staleGeneration, currentGeneration, "注入する旧世代は現在世代と異なること")
        let pendingGenerationBeforeCompletion = service.pendingPlaybackGenerationForTesting

        service.handleSeekCompletion(finished: true, generation: staleGeneration)

        XCTAssertFalse(service.isPlaying, "古い世代の seek 完了で再生を開始してはならない")
        XCTAssertFalse(service.hasActiveTimeObserver, "古い世代の seek 完了で timeObserver を登録してはならない")
        XCTAssertEqual(service.pendingStartTimeForTesting, 2.0, "後者のセグメントの開始位置を保持すること")
        XCTAssertEqual(service.pendingPlaybackGenerationForTesting, pendingGenerationBeforeCompletion)
        XCTAssertEqual(service.playbackGenerationForTesting, currentGeneration)
        XCTAssertEqual(service.currentSegmentEndTime, 2.5, "後者のセグメントの終了時刻を保持すること")

        // 現在世代でも、別の seek に割り込まれた完了（finished=false）では開始しないこと。
        service.handleSeekCompletion(finished: false, generation: currentGeneration)

        XCTAssertFalse(service.isPlaying)
        XCTAssertFalse(service.hasActiveTimeObserver)
        XCTAssertEqual(service.pendingStartTimeForTesting, 2.0)
        XCTAssertEqual(service.pendingPlaybackGenerationForTesting, pendingGenerationBeforeCompletion)

        // 現在世代の完了でだけ再生を開始し、開始待ち状態を解除すること（空振りテストを防ぐ）。
        service.handleSeekCompletion(finished: true, generation: currentGeneration)

        XCTAssertTrue(service.isPlaying)
        XCTAssertTrue(service.hasActiveTimeObserver)
        XCTAssertNil(service.pendingStartTimeForTesting)
        XCTAssertEqual(service.pendingPlaybackGenerationForTesting, 0)
        XCTAssertEqual(service.currentSegmentEndTime, 2.5)
    }

    // 開始位置が異なるセグメントを連続再生し、先行セグメントの seek 完了が後から届いても、
    // 実再生が後者の開始位置から始まり、後者の終了時刻でだけ完了すること。
    func testConsecutivePlaySegmentWithDifferentStartsKeepsLatestStartAndEnd() async throws {
        var firstFinishCount = 0
        var secondFinishCount = 0
        service.load(url: tempAudioURL)
        service.playSegment(start: 0.2, end: 0.6) {
            firstFinishCount += 1
        }
        let staleGeneration = service.playbackGenerationForTesting
        service.playSegment(start: 2.0, end: 2.6) {
            secondFinishCount += 1
        }
        XCTAssertNotEqual(staleGeneration, service.playbackGenerationForTesting, "注入する旧世代は現在世代と異なること")

        // 後者の開始前に、先行セグメントの seek 完了が遅れて届く。
        service.handleSeekCompletion(finished: true, generation: staleGeneration)
        XCTAssertFalse(service.isPlaying)
        XCTAssertEqual(service.pendingStartTimeForTesting, 2.0)

        let started = await waitUntil(timeout: 3.0) {
            self.service.isPlaying
                && self.service.hasActiveTimeObserver
                && self.service.currentPlaybackTime > 0
        }
        XCTAssertTrue(started, "後者のセグメントの再生が開始されること")
        XCTAssertGreaterThanOrEqual(service.currentPlaybackTime, 1.95, "後者のセグメントの開始位置から再生すること")
        XCTAssertEqual(service.currentSegmentEndTime, 2.6)

        let completed = await waitUntil(timeout: 3.0) {
            secondFinishCount > 0
        }
        XCTAssertTrue(completed, "後者のセグメント終了時に完了コールバックが発火すること")
        XCTAssertEqual(secondFinishCount, 1)
        XCTAssertEqual(firstFinishCount, 0, "先行セグメントの完了コールバックは発火してはならない")
        XCTAssertGreaterThanOrEqual(service.currentPlaybackTime, 2.6, "後者のセグメントの終了時刻まで再生すること")
        XCTAssertFalse(service.isPlaying)
        XCTAssertFalse(service.hasActiveTimeObserver)
    }
}
