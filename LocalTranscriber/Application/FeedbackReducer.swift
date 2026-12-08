import Foundation

struct FeedbackToastState: Equatable, Sendable {
    let id: UUID
    let text: String
    let icon: String
    let hasAction: Bool
    let dismissAfterNanoseconds: UInt64
}

struct FeedbackState: Equatable, Sendable {
    fileprivate(set) var errorMessage: String?
    fileprivate(set) var inlineErrorTitle: String?
    fileprivate(set) var inlineErrorMessage: String?
    fileprivate(set) var canRetryError = false
    fileprivate(set) var criticalErrorTitle: String?
    fileprivate(set) var criticalErrorMessage: String?
    fileprivate(set) var toast: FeedbackToastState?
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
            state.errorMessage = nil
            state.inlineErrorTitle = nil
            state.inlineErrorMessage = nil
            state.canRetryError = false
            state.criticalErrorTitle = nil
            state.criticalErrorMessage = nil
            return .changed

        case .presentInline(let title, let message, let canRetry):
            state.errorMessage = message
            state.inlineErrorTitle = title
            state.inlineErrorMessage = message
            state.canRetryError = canRetry
            state.criticalErrorTitle = nil
            state.criticalErrorMessage = nil
            return .changed

        case .presentCritical(let title, let message):
            state.errorMessage = message
            state.criticalErrorTitle = title
            state.criticalErrorMessage = message
            state.inlineErrorTitle = nil
            state.inlineErrorMessage = nil
            state.canRetryError = false
            return .changed

        case .dismissInline:
            state.inlineErrorTitle = nil
            state.inlineErrorMessage = nil
            state.canRetryError = false
            if state.criticalErrorMessage == nil {
                state.errorMessage = nil
            }
            return .changed

        case .dismissCritical:
            state.criticalErrorTitle = nil
            state.criticalErrorMessage = nil
            state.errorMessage = nil
            return .changed

        case .showToast(let id, let text, let icon, let hasAction):
            state.toast = FeedbackToastState(
                id: id,
                text: text,
                icon: icon,
                hasAction: hasAction,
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
