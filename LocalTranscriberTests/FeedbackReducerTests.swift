import XCTest

@testable import LocalTranscriber

final class FeedbackReducerTests: XCTestCase {
    func testInlineErrorClearsCriticalError() {
        var state = FeedbackState()
        _ = FeedbackReducer.reduce(&state, event: .presentCritical(title: "critical", message: "critical message"))

        let effect = FeedbackReducer.reduce(
            &state,
            event: .presentInline(title: "inline", message: "inline message", canRetry: true)
        )

        XCTAssertEqual(effect, .changed)
        XCTAssertEqual(state.errorMessage, "inline message")
        XCTAssertEqual(state.inlineErrorTitle, "inline")
        XCTAssertEqual(state.inlineErrorMessage, "inline message")
        XCTAssertTrue(state.canRetryError)
        XCTAssertNil(state.criticalErrorTitle)
        XCTAssertNil(state.criticalErrorMessage)
    }

    func testCriticalErrorClearsInlineErrorAndRetry() {
        var state = FeedbackState()
        _ = FeedbackReducer.reduce(
            &state,
            event: .presentInline(title: "inline", message: "inline message", canRetry: true)
        )

        _ = FeedbackReducer.reduce(&state, event: .presentCritical(title: "critical", message: "critical message"))

        XCTAssertEqual(state.errorMessage, "critical message")
        XCTAssertEqual(state.criticalErrorTitle, "critical")
        XCTAssertEqual(state.criticalErrorMessage, "critical message")
        XCTAssertNil(state.inlineErrorTitle)
        XCTAssertNil(state.inlineErrorMessage)
        XCTAssertFalse(state.canRetryError)
    }

    func testDismissInlineClearsSharedMessageOnlyWhenNoCriticalErrorRemains() {
        var state = FeedbackState()
        _ = FeedbackReducer.reduce(
            &state,
            event: .presentInline(title: "inline", message: "inline message", canRetry: false)
        )

        _ = FeedbackReducer.reduce(&state, event: .dismissInline)

        XCTAssertNil(state.inlineErrorTitle)
        XCTAssertNil(state.inlineErrorMessage)
        XCTAssertNil(state.errorMessage)
    }

    func testDismissInlineKeepsSharedMessageWhileCriticalErrorRemains() {
        var state = FeedbackState()
        _ = FeedbackReducer.reduce(&state, event: .presentCritical(title: "critical", message: "critical message"))

        _ = FeedbackReducer.reduce(&state, event: .dismissInline)

        XCTAssertEqual(state.errorMessage, "critical message")
        XCTAssertEqual(state.criticalErrorTitle, "critical")
        XCTAssertEqual(state.criticalErrorMessage, "critical message")
    }

    func testDismissCriticalClearsCriticalErrorAndKeepsToast() {
        var state = FeedbackState()
        let toastID = UUID()
        _ = FeedbackReducer.reduce(&state, event: .presentCritical(title: "critical", message: "critical message"))
        _ = FeedbackReducer.reduce(
            &state,
            event: .showToast(id: toastID, text: "toast", icon: "info", hasAction: false)
        )

        _ = FeedbackReducer.reduce(&state, event: .dismissCritical)

        XCTAssertNil(state.errorMessage)
        XCTAssertNil(state.criticalErrorTitle)
        XCTAssertNil(state.criticalErrorMessage)
        XCTAssertNil(state.inlineErrorTitle)
        XCTAssertNil(state.inlineErrorMessage)
        XCTAssertFalse(state.canRetryError)
        XCTAssertEqual(state.toast?.id, toastID)
    }

    func testDismissCriticalDoesNotClearInlineErrorMessage() {
        var state = FeedbackState()
        _ = FeedbackReducer.reduce(
            &state,
            event: .presentInline(title: "inline", message: "inline message", canRetry: true)
        )

        _ = FeedbackReducer.reduce(&state, event: .dismissCritical)

        XCTAssertEqual(state.errorMessage, "inline message")
        XCTAssertEqual(state.inlineErrorMessage, "inline message")
        XCTAssertNil(state.criticalErrorMessage)
    }

    func testToastDurationDependsOnAction() {
        var state = FeedbackState()
        let plainID = UUID()
        let actionID = UUID()

        _ = FeedbackReducer.reduce(
            &state,
            event: .showToast(id: plainID, text: "plain", icon: "info", hasAction: false)
        )
        XCTAssertEqual(state.toast?.dismissAfterNanoseconds, 2_500_000_000)

        _ = FeedbackReducer.reduce(
            &state,
            event: .showToast(id: actionID, text: "action", icon: "info", hasAction: true)
        )
        XCTAssertEqual(state.toast?.dismissAfterNanoseconds, 7_000_000_000)
    }

    func testMatchingToastDismissalClearsToast() {
        var state = FeedbackState()
        let toastID = UUID()
        _ = FeedbackReducer.reduce(
            &state,
            event: .showToast(id: toastID, text: "toast", icon: "info", hasAction: false)
        )

        let effect = FeedbackReducer.reduce(&state, event: .dismissToast(id: toastID))

        XCTAssertEqual(effect, .changed)
        XCTAssertNil(state.toast)
    }

    func testStaleToastDismissalIsIgnored() {
        var state = FeedbackState()
        let staleID = UUID()
        let currentID = UUID()
        _ = FeedbackReducer.reduce(
            &state,
            event: .showToast(id: staleID, text: "stale", icon: "info", hasAction: false)
        )
        _ = FeedbackReducer.reduce(
            &state,
            event: .showToast(id: currentID, text: "current", icon: "info", hasAction: false)
        )

        let effect = FeedbackReducer.reduce(&state, event: .dismissToast(id: staleID))

        XCTAssertEqual(effect, .unchanged)
        XCTAssertEqual(state.toast?.id, currentID)
    }

    func testClearErrorsDoesNotDismissToast() {
        var state = FeedbackState()
        let toastID = UUID()
        _ = FeedbackReducer.reduce(
            &state,
            event: .presentInline(title: "inline", message: "inline message", canRetry: true)
        )
        _ = FeedbackReducer.reduce(
            &state,
            event: .showToast(id: toastID, text: "toast", icon: "info", hasAction: false)
        )

        _ = FeedbackReducer.reduce(&state, event: .clearErrors)

        XCTAssertNil(state.errorMessage)
        XCTAssertNil(state.inlineErrorTitle)
        XCTAssertFalse(state.canRetryError)
        XCTAssertEqual(state.toast?.id, toastID)
    }
    func testNoOpErrorClearAndDismissEventsAreUnchanged() {
        var state = FeedbackState()

        XCTAssertEqual(FeedbackReducer.reduce(&state, event: .clearErrors), .unchanged)
        XCTAssertEqual(FeedbackReducer.reduce(&state, event: .dismissInline), .unchanged)
        XCTAssertEqual(FeedbackReducer.reduce(&state, event: .dismissCritical), .unchanged)
    }

}
