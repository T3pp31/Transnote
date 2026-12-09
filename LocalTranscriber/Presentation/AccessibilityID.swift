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
}
