import Foundation

/// UI テストおよびアクセシビリティ検証で参照する言語非依存の識別子。
/// 表示文字列（日本語/英語）に依存せず、構造ベースで要素を特定するために使う。
enum AccessibilityID {
    static let emptyState = "main.emptyState"
    static let historyButton = "main.historyButton"
    static let settingsButton = "main.settingsButton"
    static let exportMenu = "main.exportMenu"
    static let startTranscriptionButton = "main.startTranscriptionButton"
    static let dropZone = "dropZone.container"
    static let openFileButton = "dropZone.openFileButton"
    static let settingsCloseButton = "settings.closeButton"
    static let settingsFooterCloseButton = "settings.footerCloseButton"

    static let transcriptTextEditor = "transcript.textEditor"
    static let transcriptResultText = "transcript.resultText"
    static let displayModePicker = "transcript.displayModePicker"
    static let copyButton = "transcript.copyButton"
    static let segmentPlaybackContainer = "transcript.segments"
    static let segmentPauseResumeButton = "transcript.segmentPauseResumeButton"

    static let statusBarCancelButton = "statusBar.cancelButton"

    static let toast = "toast.container"

    static let historySearchField = "history.searchField"
    static let historyList = "history.list"
    static let historyCloseButton = "history.closeButton"

    static let recoveryRestoreButton = "recovery.restoreButton"
    static let recoveryDiscardButton = "recovery.discardButton"

    /// 履歴復元ボタンの識別子。UUID ではなく表示順の index ベースで安定させる。
    static func historyRestoreButton(index: Int) -> String {
        "history.restoreButton.\(index)"
    }

    /// セグメント行の識別子。UUID ではなく表示順の index ベースで安定させる。
    static func segmentRow(index: Int) -> String {
        "transcript.segmentRow.\(index)"
    }
}
