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
}
