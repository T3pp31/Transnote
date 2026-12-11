import XCTest

@testable import LocalTranscriber

final class WorkflowReducerTests: XCTestCase {
    func testStartActivatesOperation() {
        var state = WorkflowState()
        let id = UUID()

        let effect = WorkflowReducer.reduce(&state, event: .start(kind: .importing, id: id))

        XCTAssertEqual(effect, .started)
        XCTAssertEqual(state.activeOperation, WorkflowOperation(kind: .importing, id: id))
        XCTAssertFalse(state.isIdle)
    }

    func testStartIsRejectedWhileAnotherOperationIsActive() {
        var state = WorkflowState()
        let activeID = UUID()
        XCTAssertEqual(
            WorkflowReducer.reduce(&state, event: .start(kind: .importing, id: activeID)),
            .started
        )

        let effect = WorkflowReducer.reduce(&state, event: .start(kind: .transcription, id: UUID()))

        XCTAssertEqual(effect, .rejectedBusy(active: .importing))
        XCTAssertEqual(state.activeOperation, WorkflowOperation(kind: .importing, id: activeID))
    }

    func testStartIsRejectedWhenSameOperationKindIsAlreadyActive() {
        var state = WorkflowState()
        let activeID = UUID()
        XCTAssertEqual(
            WorkflowReducer.reduce(&state, event: .start(kind: .transcription, id: activeID)),
            .started
        )

        let effect = WorkflowReducer.reduce(&state, event: .start(kind: .transcription, id: UUID()))

        XCTAssertEqual(effect, .rejectedBusy(active: .transcription))
        XCTAssertEqual(state.activeOperation, WorkflowOperation(kind: .transcription, id: activeID))
    }

    func testFinishWithMatchingIDCompletesOperation() {
        var state = WorkflowState()
        let id = UUID()
        XCTAssertEqual(
            WorkflowReducer.reduce(&state, event: .start(kind: .modelDownload, id: id)),
            .started
        )

        let effect = WorkflowReducer.reduce(&state, event: .finish(kind: .modelDownload, id: id))

        XCTAssertEqual(effect, .finished)
        XCTAssertNil(state.activeOperation)
        XCTAssertTrue(state.isIdle)
    }

    func testFinishWithStaleIDIsIgnored() {
        var state = WorkflowState()
        let activeID = UUID()
        XCTAssertEqual(
            WorkflowReducer.reduce(&state, event: .start(kind: .transcription, id: activeID)),
            .started
        )

        let effect = WorkflowReducer.reduce(&state, event: .finish(kind: .transcription, id: UUID()))

        XCTAssertEqual(effect, .ignored)
        XCTAssertEqual(state.activeOperation, WorkflowOperation(kind: .transcription, id: activeID))
    }

    func testFinishWithDifferentKindAndMatchingIDIsIgnored() {
        var state = WorkflowState()
        let id = UUID()
        XCTAssertEqual(
            WorkflowReducer.reduce(&state, event: .start(kind: .importing, id: id)),
            .started
        )

        let effect = WorkflowReducer.reduce(&state, event: .finish(kind: .transcription, id: id))

        XCTAssertEqual(effect, .ignored)
        XCTAssertEqual(state.activeOperation, WorkflowOperation(kind: .importing, id: id))
    }

    func testCancelClearsMatchingOperation() {
        var state = WorkflowState()
        let id = UUID()
        XCTAssertEqual(
            WorkflowReducer.reduce(&state, event: .start(kind: .modelDownload, id: id)),
            .started
        )

        let effect = WorkflowReducer.reduce(&state, event: .cancel(kind: .modelDownload, id: id))

        XCTAssertEqual(effect, .cancelled)
        XCTAssertNil(state.activeOperation)
    }

    func testCancelDoesNotClearDifferentOperationKind() {
        var state = WorkflowState()
        let id = UUID()
        XCTAssertEqual(
            WorkflowReducer.reduce(&state, event: .start(kind: .importing, id: id)),
            .started
        )

        let effect = WorkflowReducer.reduce(&state, event: .cancel(kind: .transcription, id: id))

        XCTAssertEqual(effect, .ignored)
        XCTAssertEqual(state.activeOperation, WorkflowOperation(kind: .importing, id: id))
    }

    func testStaleCompletionCannotClearOperationStartedAfterCancellation() {
        var state = WorkflowState()
        let staleID = UUID()
        let replacementID = UUID()
        XCTAssertEqual(
            WorkflowReducer.reduce(&state, event: .start(kind: .transcription, id: staleID)),
            .started
        )
        XCTAssertEqual(
            WorkflowReducer.reduce(&state, event: .cancel(kind: .transcription, id: staleID)),
            .cancelled
        )
        XCTAssertEqual(
            WorkflowReducer.reduce(&state, event: .start(kind: .transcription, id: replacementID)),
            .started
        )

        let effect = WorkflowReducer.reduce(&state, event: .finish(kind: .transcription, id: staleID))

        XCTAssertEqual(effect, .ignored)
        XCTAssertEqual(state.activeOperation, WorkflowOperation(kind: .transcription, id: replacementID))
    }

    func testCancelWithStaleIDDoesNotClearReplacementOperation() {
        var state = WorkflowState()
        let staleID = UUID()
        let replacementID = UUID()
        XCTAssertEqual(
            WorkflowReducer.reduce(&state, event: .start(kind: .transcription, id: staleID)),
            .started
        )
        XCTAssertEqual(
            WorkflowReducer.reduce(&state, event: .cancel(kind: .transcription, id: staleID)),
            .cancelled
        )
        XCTAssertEqual(
            WorkflowReducer.reduce(&state, event: .start(kind: .transcription, id: replacementID)),
            .started
        )

        let effect = WorkflowReducer.reduce(&state, event: .cancel(kind: .transcription, id: staleID))

        XCTAssertEqual(effect, .ignored)
        XCTAssertEqual(state.activeOperation, WorkflowOperation(kind: .transcription, id: replacementID))
    }

    func testInactiveFinishAndCancelAreIgnored() {
        var state = WorkflowState()

        XCTAssertEqual(
            WorkflowReducer.reduce(&state, event: .finish(kind: .importing, id: UUID())),
            .ignored
        )
        XCTAssertEqual(
            WorkflowReducer.reduce(&state, event: .cancel(kind: .modelDownload, id: UUID())),
            .ignored
        )
        XCTAssertNil(state.activeOperation)
    }
}
