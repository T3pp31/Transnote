import AVFoundation
import Foundation

@MainActor
final class AudioPlayerService {
    private let timeObserverInterval: TimeInterval

    nonisolated init(timeObserverInterval: TimeInterval = 0.05) {
        self.timeObserverInterval = timeObserverInterval
    }

    private var player: AVPlayer?
    private var timeObserver: Any?
    private var endOfItemObserver: NSObjectProtocol?
    private var statusObservation: NSKeyValueObservation?
    private var segmentEndTime: TimeInterval = 0
    private var onFinished: (() -> Void)?
    private var pendingStartTime: TimeInterval?
    /// 開始待ち中に pause() された場合の開始位置。resume() で seek・監視登録を再開するために保持する。
    private var pausedPendingStartTime: TimeInterval?
    /// 再生の世代番号。playSegment を呼ぶたびに加算し、古い seek 完了コールバックを無視するために使う。
    private var playbackGeneration = 0
    /// pendingStartTime に対応する世代番号。ステータス監視経由で開始する際に使用する。
    private var pendingPlaybackGeneration = 0

    private(set) var isPlaying = false
    private(set) var currentSegmentEndTime: TimeInterval = 0
    private(set) var loadedURL: URL?
    /// 現在の再生位置（秒）。再生していない場合は最後の値を保持する。
    private(set) var currentPlaybackTime: TimeInterval = 0
    /// 現在読み込み中の音声の長さ（秒）。
    private(set) var duration: TimeInterval = 0
    /// 再生位置更新時のコールバック（現在秒, セグメント長秒）。
    var onPlaybackTimeUpdate: ((TimeInterval, TimeInterval) -> Void)?

    var hasActiveTimeObserver: Bool {
        timeObserver != nil
    }

    /// テスト専用: 現在の AVPlayerItem を参照する。
    var currentItemForTesting: AVPlayerItem? {
        player?.currentItem
    }

    /// テスト専用: 現在の再生世代番号を参照する。採番規則に依存せず古い世代を作るために使う。
    var playbackGenerationForTesting: Int {
        playbackGeneration
    }

    /// テスト専用: 開始待ち中のセグメント開始位置を参照する。
    var pendingStartTimeForTesting: TimeInterval? {
        pendingStartTime
    }

    /// テスト専用: 開始待ち中のセグメントに対応する世代番号を参照する。
    var pendingPlaybackGenerationForTesting: Int {
        pendingPlaybackGeneration
    }

    func load(url: URL) {
        stop(resetPlayer: false)
        let item = AVPlayerItem(url: url)
        player = AVPlayer(playerItem: item)
        loadedURL = url
        currentPlaybackTime = 0
        duration = 0
    }

    func playSegment(
        start: TimeInterval,
        end: TimeInterval,
        onFinished: (() -> Void)? = nil
    ) {
        clearSegmentPlayback()
        cancelStatusObservation()

        guard let player else {
            AppLogger.error("Audio playback failed: player is not loaded", logger: AppLogger.general)
            return
        }

        guard end > start else {
            AppLogger.error("Audio playback failed: invalid segment range \(start)-\(end)", logger: AppLogger.general)
            onFinished?()
            return
        }

        segmentEndTime = end
        currentSegmentEndTime = end
        self.onFinished = onFinished
        pendingStartTime = start
        // 新しい再生リクエストごとに世代を進めてから開始する（古い seek コールバックを無効化するため）
        if !startPlaybackOrObserveStatus(of: player, at: start) {
            AppLogger.error("Audio playback failed: player item is missing", logger: AppLogger.general)
            onFinished?()
        }
    }

    /// 一時停止する（現在位置または開始待ち位置を保持）。
    func pause() {
        if timeObserver == nil, let pendingStart = pendingStartTime {
            pausedPendingStartTime = pendingStart
        }
        if isPlaying {
            player?.pause()
            isPlaying = false
        }
        invalidatePendingPlayback()
    }

    /// 一時停止から再開する。
    func resume() {
        guard !isPlaying, let player else { return }

        if let start = pausedPendingStartTime {
            pausedPendingStartTime = nil
            pendingStartTime = start
            if !startPlaybackOrObserveStatus(of: player, at: start) {
                finishSegmentPlayback()
            }
            return
        }

        // 監視中のアクティブなセグメントが無い場合（終了済み・未開始）は再生を再開しない。
        guard timeObserver != nil else { return }
        player.play()
        isPlaying = true
    }

    func stop() {
        stop(resetPlayer: true)
    }

    private func stop(resetPlayer: Bool) {
        invalidatePendingPlayback()
        clearSegmentPlayback()
        cancelStatusObservation()
        player?.pause()
        isPlaying = false
        segmentEndTime = 0
        pendingStartTime = nil
        pausedPendingStartTime = nil
        pendingPlaybackGeneration = 0

        if resetPlayer {
            player = nil
            loadedURL = nil
        }
    }

    func handlePlayerItemStatusChange(_ item: AVPlayerItem, generation: Int) {
        // 旧 item / 旧世代の通知は、現在の再生の statusObservation を解除したり
        // 再生を終了させたりしないよう、分岐より前にまとめて無視する。
        guard playbackGeneration == generation, item === player?.currentItem else { return }
        switch item.status {
        case .readyToPlay:
            cancelStatusObservation()
            guard pendingPlaybackGeneration == playbackGeneration else { return }
            if let start = pendingStartTime {
                beginPlayback(at: start, generation: pendingPlaybackGeneration)
            }
        case .failed:
            cancelStatusObservation()
            let message = item.error?.localizedDescription ?? "unknown error"
            AppLogger.error("Audio playback failed to load: \(message)", logger: AppLogger.general)
            finishSegmentPlayback()
        case .unknown:
            break
        @unknown default:
            break
        }
    }

    /// 再生の世代を進めたうえで、item が準備完了なら seek・再生を開始し、未完了ならステータス監視を登録する。
    /// - Returns: player に item が無く、開始も監視登録もできなかった場合は false（世代は進めたまま）。
    private func startPlaybackOrObserveStatus(of player: AVPlayer, at start: TimeInterval) -> Bool {
        playbackGeneration += 1
        let generation = playbackGeneration

        guard let item = player.currentItem else { return false }
        if item.status == .readyToPlay {
            beginPlayback(at: start, generation: generation)
        } else {
            pendingPlaybackGeneration = generation
            statusObservation = item.observe(\.status, options: [.new, .initial]) { [weak self] item, _ in
                Task { @MainActor in
                    self?.handlePlayerItemStatusChange(item, generation: generation)
                }
            }
        }
        return true
    }

    private func beginPlayback(at start: TimeInterval, generation: Int) {
        guard let player else { return }

        let startTime = CMTime(seconds: start, preferredTimescale: 600)
        player.seek(to: startTime, toleranceBefore: .zero, toleranceAfter: .zero) { [weak self] finished in
            Task { @MainActor in
                self?.handleSeekCompletion(finished: finished, generation: generation)
            }
        }
    }

    /// seek 完了時の処理。テストから任意の世代・完了フラグで同期的に駆動できるよう internal にしている。
    func handleSeekCompletion(finished: Bool, generation: Int) {
        // 古い seek の完了コールバックは無視する（世代が異なる場合）
        guard playbackGeneration == generation else { return }

        guard finished else {
            // seek が別の seek に割り込まれた場合。ここでは完了扱いにせず何もしない
            return
        }
        pendingStartTime = nil
        pendingPlaybackGeneration = 0
        player?.play()
        isPlaying = true
        installTimeObserver()
    }

    private func installTimeObserver() {
        guard let player else { return }
        removeTimeObserver()

        let interval = CMTime(seconds: timeObserverInterval, preferredTimescale: 600)
        timeObserver = player.addPeriodicTimeObserver(forInterval: interval, queue: .main) { [weak self] time in
            guard let self else { return }
            self.currentPlaybackTime = time.seconds
            let itemDuration = self.player?.currentItem?.duration.seconds ?? 0
            if itemDuration.isFinite && itemDuration > 0 {
                self.duration = itemDuration
            }
            if time.seconds >= self.segmentEndTime {
                self.finishSegmentPlayback()
            } else {
                self.onPlaybackTimeUpdate?(time.seconds, self.segmentEndTime)
            }
        }

        if let item = player.currentItem {
            endOfItemObserver = NotificationCenter.default.addObserver(
                forName: .AVPlayerItemDidPlayToEndTime,
                object: item,
                queue: .main
            ) { [weak self] _ in
                Task { @MainActor in
                    guard let self, self.timeObserver != nil else { return }
                    self.finishSegmentPlayback()
                }
            }
        }
    }

    private func finishSegmentPlayback() {
        let callback = onFinished
        clearSegmentPlayback()
        cancelStatusObservation()
        callback?()
    }

    private func clearSegmentPlayback() {
        removeTimeObserver()
        player?.pause()
        isPlaying = false
        onFinished = nil
        pendingStartTime = nil
        pausedPendingStartTime = nil
        pendingPlaybackGeneration = 0
    }

    private func cancelStatusObservation() {
        statusObservation = nil
    }

    private func removeTimeObserver() {
        if let timeObserver, let player {
            player.removeTimeObserver(timeObserver)
        }
        timeObserver = nil
        if let endOfItemObserver {
            NotificationCenter.default.removeObserver(endOfItemObserver)
        }
        endOfItemObserver = nil
    }

    /// 保留中の開始だけを無効化し、再開後の終了通知用に完了コールバックは保持する。
    private func invalidatePendingPlayback() {
        playbackGeneration += 1
        pendingStartTime = nil
        pendingPlaybackGeneration = 0
        cancelStatusObservation()
    }
}

extension AudioPlayerService: AudioPlaying {}
