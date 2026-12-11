import SwiftUI

extension MainWindowViewModel {
    func playSegment(_ segment: TranscriptSegment) {
        refreshSelectedFileAvailability()
        guard let file = existingSelectedFile else {
            showToast(
                NSLocalizedString("音声ファイルが見つからないため再生できません", comment: "Audio file missing for playback"),
                icon: "exclamationmark.triangle.fill"
            )
            return
        }

        if audioPlayer.loadedURL != file.url {
            audioPlayer.load(url: file.url)
        }

        let segmentID = segment.id
        applyPlaybackEvent(
            .start(
                segmentID: segmentID,
                positionText: Self.remainingTimeText(
                    current: 0,
                    duration: segment.endTime - segment.startTime
                )
            )
        )
        audioPlayer.playSegment(
            start: segment.startTime,
            end: segment.endTime
        ) { [weak self] in
            guard let self else { return }
            self.applyPlaybackEvent(.finish(segmentID: segmentID))
        }
    }

    /// 現在の再生位置とセグメント長から残り時間を表示する。
    /// 時刻監視は 0.05 秒間隔で呼ばれるため、秒単位の表示が変わるときだけ公開して再描画を間引く。
    func updatePlaybackPosition(current: TimeInterval, duration: TimeInterval) {
        let text = Self.remainingTimeText(current: current, duration: duration)
        applyPlaybackEvent(.updatePositionText(text))
    }

    private static func remainingTimeText(current: TimeInterval, duration: TimeInterval) -> String {
        let remaining = max(0, duration - current)
        let totalSeconds = Int(remaining.rounded())
        return String(format: "%02ld:%02ld", totalSeconds / 60, totalSeconds % 60)
    }

    func pausePlayback() {
        audioPlayer.pause()
        applyPlaybackEvent(.pause)
    }

    func resumePlayback() {
        audioPlayer.resume()
        applyPlaybackEvent(.resume)
    }

    func stopPlayback() {
        audioPlayer.stop()
        applyPlaybackEvent(.stop)
    }

}
