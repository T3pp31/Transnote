import XCTest

@testable import LocalTranscriber

final class PlaybackReducerTests: XCTestCase {
    func testStartActivatesSegmentPlayback() {
        var state = PlaybackState()
        let segmentID = UUID()

        let effect = PlaybackReducer.reduce(
            &state,
            event: .start(segmentID: segmentID, positionText: "00:10")
        )

        XCTAssertEqual(effect, .changed)
        XCTAssertEqual(state.segmentID, segmentID)
        XCTAssertEqual(state.positionText, "00:10")
        XCTAssertFalse(state.isPaused)
    }

    func testFinishWithMatchingSegmentClearsPlaybackState() {
        var state = PlaybackState()
        let segmentID = UUID()
        _ = PlaybackReducer.reduce(&state, event: .start(segmentID: segmentID, positionText: "00:10"))
        _ = PlaybackReducer.reduce(&state, event: .pause)

        let effect = PlaybackReducer.reduce(&state, event: .finish(segmentID: segmentID))

        XCTAssertEqual(effect, .changed)
        XCTAssertNil(state.segmentID)
        XCTAssertEqual(state.positionText, "")
        XCTAssertFalse(state.isPaused)
    }

    func testFinishWithStaleSegmentIsIgnored() {
        var state = PlaybackState()
        let segmentID = UUID()
        _ = PlaybackReducer.reduce(&state, event: .start(segmentID: segmentID, positionText: "00:10"))

        let effect = PlaybackReducer.reduce(&state, event: .finish(segmentID: UUID()))

        XCTAssertEqual(effect, .unchanged)
        XCTAssertEqual(state.segmentID, segmentID)
        XCTAssertEqual(state.positionText, "00:10")
    }

    func testRepeatedPositionTextIsIgnored() {
        var state = PlaybackState()
        _ = PlaybackReducer.reduce(&state, event: .updatePositionText("00:10"))

        let effect = PlaybackReducer.reduce(&state, event: .updatePositionText("00:10"))

        XCTAssertEqual(effect, .unchanged)
        XCTAssertEqual(state.positionText, "00:10")
    }

    func testStopClearsSegmentAndPauseWithoutClearingPositionText() {
        var state = PlaybackState()
        let segmentID = UUID()
        _ = PlaybackReducer.reduce(&state, event: .start(segmentID: segmentID, positionText: "00:10"))
        _ = PlaybackReducer.reduce(&state, event: .pause)

        let effect = PlaybackReducer.reduce(&state, event: .stop)

        XCTAssertEqual(effect, .changed)
        XCTAssertNil(state.segmentID)
        XCTAssertFalse(state.isPaused)
        XCTAssertEqual(state.positionText, "00:10")
    }

    func testExternalStateSettersRemainExplicitEvents() {
        var state = PlaybackState()
        let segmentID = UUID()

        _ = PlaybackReducer.reduce(&state, event: .setSegmentID(segmentID))
        _ = PlaybackReducer.reduce(&state, event: .setPaused(true))
        _ = PlaybackReducer.reduce(&state, event: .setPositionText("00:03"))

        XCTAssertEqual(state.segmentID, segmentID)
        XCTAssertTrue(state.isPaused)
        XCTAssertEqual(state.positionText, "00:03")
    }
}
