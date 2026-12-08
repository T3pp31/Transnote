import AppKit
import Foundation

/// pasteboard と workspace への OS 依存操作を集約するアダプタ。
@MainActor
struct AppKitSystemActions: SystemActionPerforming {
    init() {}

    func copyText(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    func revealFile(at url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
