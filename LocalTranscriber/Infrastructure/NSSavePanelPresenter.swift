import AppKit
import Foundation
import UniformTypeIdentifiers

/// NSSavePanel の生成・表示を行う AppKit アダプタ。
struct NSSavePanelPresenter: SavePanelPresenting {
    init() {}

    @MainActor
    func presentSavePanel(defaultFileName: String, allowedFileExtensions: [String], initialDirectoryURL: URL?) -> URL? {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = defaultFileName
        panel.allowedContentTypes = allowedFileExtensions.map { UTType(filenameExtension: $0) ?? .plainText }
        panel.directoryURL = initialDirectoryURL
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url
    }
}
