import Foundation

struct FeedbackToastState: Equatable, Sendable {
    let id: UUID
    let text: String
    let icon: String
    let dismissAfterNanoseconds: UInt64
}

struct FeedbackState: Equatable, Sendable {
    fileprivate(set) var inlineErrorTitle: String?
    fileprivate(set) var inlineErrorMessage: String?
    fileprivate(set) var canRetryError = false
    fileprivate(set) var criticalErrorTitle: String?
    fileprivate(set) var criticalErrorMessage: String?
    fileprivate(set) var toast: FeedbackToastState?

    var errorMessage: String? {
        inlineErrorMessage ?? criticalErrorMessage
    }
}

enum FeedbackEvent: Equatable, Sendable {
    case clearErrors
    case presentInline(title: String, message: String, canRetry: Bool)
    case presentCritical(title: String, message: String)
    case dismissInline
    case dismissCritical
    case showToast(id: UUID, text: String, icon: String, hasAction: Bool)
    case dismissToast(id: UUID)
}

enum FeedbackEffect: Equatable, Sendable {
    case changed
    case unchanged
}

enum FeedbackReducer {
    static func reduce(_ state: inout FeedbackState, event: FeedbackEvent) -> FeedbackEffect {
        switch event {
        case .clearErrors:
            let hadError =
                state.inlineErrorTitle != nil || state.inlineErrorMessage != nil || state.canRetryError
                || state.criticalErrorTitle != nil || state.criticalErrorMessage != nil
            guard hadError else { return .unchanged }
            state.inlineErrorTitle = nil
            state.inlineErrorMessage = nil
            state.canRetryError = false
            state.criticalErrorTitle = nil
            state.criticalErrorMessage = nil
            return .changed

        case .presentInline(let title, let message, let canRetry):
            state.inlineErrorTitle = title
            state.inlineErrorMessage = message
            state.canRetryError = canRetry
            state.criticalErrorTitle = nil
            state.criticalErrorMessage = nil
            return .changed

        case .presentCritical(let title, let message):
            state.criticalErrorTitle = title
            state.criticalErrorMessage = message
            state.inlineErrorTitle = nil
            state.inlineErrorMessage = nil
            state.canRetryError = false
            return .changed

        case .dismissInline:
            guard state.inlineErrorTitle != nil || state.inlineErrorMessage != nil || state.canRetryError
            else { return .unchanged }
            state.inlineErrorTitle = nil
            state.inlineErrorMessage = nil
            state.canRetryError = false
            return .changed

        case .dismissCritical:
            guard state.criticalErrorTitle != nil || state.criticalErrorMessage != nil
            else { return .unchanged }
            state.criticalErrorTitle = nil
            state.criticalErrorMessage = nil
            return .changed

        case .showToast(let id, let text, let icon, let hasAction):
            state.toast = FeedbackToastState(
                id: id,
                text: text,
                icon: icon,
                dismissAfterNanoseconds: hasAction ? 7_000_000_000 : 2_500_000_000
            )
            return .changed

        case .dismissToast(let id):
            guard state.toast?.id == id else { return .unchanged }
            state.toast = nil
            return .changed
        }
    }
}
