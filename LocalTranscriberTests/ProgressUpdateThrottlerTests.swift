import XCTest

@testable import LocalTranscriber

final class ProgressUpdateThrottlerTests: XCTestCase {
    func testSamePhaseUpdatesAreThrottledButPhaseTransitionsAndCompletionAreForwarded() {
        let throttler = ProgressUpdateThrottler(intervalNanoseconds: 100)
        let transcribing = TranscriptionProgressUpdate.make(phase: .transcribing, fraction: 0.1)

        XCTAssertTrue(throttler.shouldForward(transcribing, uptimeNanoseconds: 1_000))
        XCTAssertFalse(throttler.shouldForward(transcribing, uptimeNanoseconds: 1_050))
        XCTAssertTrue(throttler.shouldForward(transcribing, uptimeNanoseconds: 1_100))

        let loading = TranscriptionProgressUpdate.make(phase: .loadingModel, fraction: 0)
        XCTAssertTrue(throttler.shouldForward(loading, uptimeNanoseconds: 1_101))

        let finished = TranscriptionProgressUpdate.make(phase: .finished, fraction: 1)
        XCTAssertTrue(throttler.shouldForward(finished, uptimeNanoseconds: 1_102))
    }

    func testOutOfOrderTimestampDoesNotTrapOrForwardEarly() {
        let throttler = ProgressUpdateThrottler(intervalNanoseconds: 100)
        let transcribing = TranscriptionProgressUpdate.make(phase: .transcribing, fraction: 0.1)

        XCTAssertTrue(throttler.shouldForward(transcribing, uptimeNanoseconds: 1_100))
        XCTAssertFalse(throttler.shouldForward(transcribing, uptimeNanoseconds: 1_000))
    }
}
