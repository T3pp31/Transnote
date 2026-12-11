import AppKit
import Foundation
import UniformTypeIdentifiers

/// NSSavePanel の生成・表示を行う AppKit アダプタ。
struct NSSavePanelPresenter: SavePanelPresenting {

    @MainActor
    func presentSavePanel(defaultFileName: String, allowedFileExtensions: [String], initialDirectoryURL: URL?) -> URL? {
        let panel = NSSavePanel()
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = defaultFileName
        panel.allowedContentTypes = Self.allowedContentTypes(forExtensions: allowedFileExtensions)
        panel.directoryURL = initialDirectoryURL
        guard panel.runModal() == .OK, let url = panel.url else { return nil }
        return url
    }

    static func allowedContentTypes(forExtensions extensions: [String]) -> [UTType] {
        extensions.map { UTType(filenameExtension: $0, conformingTo: .text) ?? .plainText }
    }
}
