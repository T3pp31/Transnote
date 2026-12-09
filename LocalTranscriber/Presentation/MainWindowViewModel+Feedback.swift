import SwiftUI

extension MainWindowViewModel {
    func showToast(
        _ text: String, icon: String = "checkmark.circle.fill",
        action: (label: String, handler: @Sendable () -> Void)? = nil
    ) {
        toastDismissTask?.cancel()

        let toastID = UUID()
        toastAction = action.map { ToastAction(id: toastID, label: $0.label, handler: $0.handler) }
        applyFeedbackEvent(.showToast(id: toastID, text: text, icon: icon, hasAction: action != nil))
        guard let toastState = feedbackState.toast else { return }

        toastDismissTask = Task { @MainActor [weak self] in
            try? await sleepClock.sleep(nanoseconds: toastState.dismissAfterNanoseconds)
            guard let self, !Task.isCancelled else { return }
            self.clearToastAction(id: toastID)
            self.applyFeedbackEvent(.dismissToast(id: toastID))
        }
    }

    private func clearToastAction(id: UUID) {
        guard toastAction?.id == id else { return }
        toastAction = nil
    }

    func dismissToast() {
        toastDismissTask?.cancel()
        toastDismissTask = nil
        guard let toastID = feedbackState.toast?.id else { return }
        clearToastAction(id: toastID)
        applyFeedbackEvent(.dismissToast(id: toastID))
    }

}
