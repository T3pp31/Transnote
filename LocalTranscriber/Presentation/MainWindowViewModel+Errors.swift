import SwiftUI

extension MainWindowViewModel {
    func presentBusyError() {
        presentInlineError(
            title: NSLocalizedString("処理中", comment: "Busy title"),
            message: NSLocalizedString("別の処理を実行中のため開始できません。", comment: "Busy message"),
            canRetry: false,
            action: nil,
            preserveUIState: true
        )
    }

    func dismissInlineError() {
        applyFeedbackEvent(.dismissInline)
        lastRecoverableAction = nil
        restoreCompletedResultAfterDismissingErrorIfNeeded()
    }

    func dismissCriticalError() {
        applyFeedbackEvent(.dismissCritical)
        uiState = .idle
    }

    func retryLastAction() {
        guard let action = lastRecoverableAction else { return }
        clearErrors()
        switch action {
        case .transcription:
            startTranscription()
        case .modelDownload:
            downloadSelectedModel()
        case .fileImport(let url, let preferredFileName):
            selectFile(url: url, preferredFileName: preferredFileName)
        case .export(let format):
            exportTranscript(format: format)
        }
    }

    func clearErrors() {
        applyFeedbackEvent(.clearErrors)
        lastRecoverableAction = nil
        restoreCompletedResultAfterDismissingErrorIfNeeded()
    }

    private func restoreCompletedResultAfterDismissingErrorIfNeeded() {
        guard case .error = uiState else { return }
        uiState = hasTranscript ? .done : .idle
        progressDisplay = hasTranscript ? .done() : .idle()
    }

    func presentInlineError(
        title: String,
        message: String,
        canRetry: Bool,
        action: RecoverableAction?,
        preserveUIState: Bool = false
    ) {
        applyFeedbackEvent(.presentInline(title: title, message: message, canRetry: canRetry))
        lastRecoverableAction = canRetry ? action : nil
        // 開始拒否の通知では進行中操作を維持し、実際の失敗時だけ待機状態に戻す。
        if !preserveUIState {
            uiState = .idle
        }
    }

    func presentCriticalError(title: String, message: String, preserveUIState: Bool = false) {
        applyFeedbackEvent(.presentCritical(title: title, message: message))
        lastRecoverableAction = nil
        if !preserveUIState, uiState != .preparing && uiState != .transcribing {
            uiState = .idle
        }
    }

    func handleError(_ error: Error, context: ErrorContext, preserveUIState: Bool = false) {
        let message = ErrorMapper.userMessage(for: error)

        // ログには元エラー（技術詳細）を記録し、ユーザー向けメッセージとは分離する。
        // 元エラーが AppError.transcriptionFailedWithReason / AppError.exportFailedWithReason の
        // 場合は元の reason を、それ以外は error 自体を記録する。
        let logError: Error
        if let appError = error as? AppError {
            switch appError {
            case .transcriptionFailedWithReason(let reason), .exportFailedWithReason(let reason):
                logError = reason
            default:
                logError = error
            }
        } else {
            logError = error
        }
        AppLogger.error("\(logError)", logger: AppLogger.general)

        if isCriticalError(error) {
            presentCriticalError(
                title: criticalTitle(for: error),
                message: message,
                preserveUIState: preserveUIState
            )
        } else {
            let info = inlineErrorInfo(for: error, context: context)
            presentInlineError(
                title: info.title,
                message: message,
                canRetry: info.canRetry,
                action: info.action,
                preserveUIState: preserveUIState
            )
        }
        // キャンセル・失敗も VoiceOver で通知する
        AccessibilityNotification.Announcement(message).post()
    }

    private func isCriticalError(_ error: Error) -> Bool {
        guard let appError = error as? AppError else { return false }
        switch appError {
        case .invalidConfiguration, .bookmarkResolutionFailed:
            return true
        default:
            return false
        }
    }

    private func criticalTitle(for error: Error) -> String {
        guard let appError = error as? AppError else {
            return NSLocalizedString("エラー", comment: "Generic error title")
        }
        switch appError {
        case .invalidConfiguration:
            return NSLocalizedString("設定エラー", comment: "Configuration error title")
        case .bookmarkResolutionFailed:
            return NSLocalizedString("ファイルアクセスエラー", comment: "File access error title")
        default:
            return NSLocalizedString("エラー", comment: "Generic error title")
        }
    }

    private func inlineErrorInfo(
        for error: Error,
        context: ErrorContext
    ) -> (title: String, canRetry: Bool, action: RecoverableAction?) {
        switch context {
        case .fileImport(let url, let preferredFileName):
            return (
                NSLocalizedString("ファイルの読み込みエラー", comment: "File import error title"),
                true,
                .fileImport(url: url, preferredFileName: preferredFileName)
            )
        case .transcription:
            return (NSLocalizedString("文字起こしエラー", comment: "Transcription error title"), true, .transcription)
        case .modelDownload:
            return (
                NSLocalizedString("モデルのダウンロードエラー", comment: "Model download error title"),
                true,
                .modelDownload
            )
        case .export(let format):
            return (NSLocalizedString("エクスポートエラー", comment: "Export error title"), true, .export(format: format))
        case .general:
            if let appError = error as? AppError, case .modelNotDownloaded = appError {
                return (NSLocalizedString("モデル未ダウンロード", comment: "Model not downloaded title"), false, nil)
            }
            return (NSLocalizedString("エラー", comment: "Generic error title"), false, nil)
        }
    }

}
