import AppKit
import Foundation

/// pasteboard と workspace への OS 依存操作を集約するアダプタ。
struct AppKitSystemActions: SystemActionPerforming {
    init() {}

    @MainActor
    func copyText(_ text: String) {
        NSPasteboard.general.clearContents()
        NSPasteboard.general.setString(text, forType: .string)
    }

    @MainActor
    func open(_ url: URL) {
        NSWorkspace.shared.open(url)
    }

    @MainActor
    func revealFile(at url: URL) {
        NSWorkspace.shared.activateFileViewerSelecting([url])
    }
}
