import Foundation

struct PlaybackState: Equatable, Sendable {
    fileprivate(set) var segmentID: UUID?
    fileprivate(set) var positionText = ""
    fileprivate(set) var isPaused = false
}

enum PlaybackEvent: Equatable, Sendable {
    case start(segmentID: UUID, positionText: String)
    case finish(segmentID: UUID)
    case updatePositionText(String)
    case pause
    case resume
    case stop
    case setSegmentID(UUID?)
    case setPaused(Bool)
    case setPositionText(String)
}

enum PlaybackEffect: Equatable, Sendable {
    case changed
    case unchanged
}

enum PlaybackReducer {
    static func reduce(_ state: inout PlaybackState, event: PlaybackEvent) -> PlaybackEffect {
        switch event {
        case .start(let segmentID, let positionText):
            state.segmentID = segmentID
            state.isPaused = false
            state.positionText = positionText
            return .changed

        case .finish(let segmentID):
            guard state.segmentID == segmentID else { return .unchanged }
            state.segmentID = nil
            state.isPaused = false
            state.positionText = ""
            return .changed

        case .updatePositionText(let positionText):
            guard state.positionText != positionText else { return .unchanged }
            state.positionText = positionText
            return .changed

        case .pause:
            guard !state.isPaused else { return .unchanged }
            state.isPaused = true
            return .changed

        case .resume:
            guard state.isPaused else { return .unchanged }
            state.isPaused = false
            return .changed

        case .stop:
            guard state.segmentID != nil || state.isPaused else { return .unchanged }
            state.segmentID = nil
            state.isPaused = false
            return .changed

        case .setSegmentID(let segmentID):
            guard state.segmentID != segmentID else { return .unchanged }
            state.segmentID = segmentID
            return .changed

        case .setPaused(let isPaused):
            guard state.isPaused != isPaused else { return .unchanged }
            state.isPaused = isPaused
            return .changed

        case .setPositionText(let positionText):
            guard state.positionText != positionText else { return .unchanged }
            state.positionText = positionText
            return .changed
        }
    }
}
