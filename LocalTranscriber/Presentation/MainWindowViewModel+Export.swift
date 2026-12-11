import SwiftUI

extension MainWindowViewModel {
    func exportTranscript(format: ExportFormat) {
        guard var transcript = currentTranscript else { return }

        let savedExportDirectory = fileAccess.loadLastExportDirectory()
        var didBeginSavedDirectoryAccess = false

        if let savedDirectory = savedExportDirectory {
            do {
                try fileAccess.beginAccess(url: savedDirectory)
                didBeginSavedDirectoryAccess = true
            } catch {
                AppLogger.info(
                    "Skipped last export directory restore: \(error.localizedDescription)",
                    logger: AppLogger.fileAccess
                )
            }
        }

        defer {
            if didBeginSavedDirectoryAccess, let savedDirectory = savedExportDirectory {
                fileAccess.endAccess(url: savedDirectory)
            }
        }

        let url = savePanelPresenter.presentSavePanel(
            defaultFileName: defaultExportFilename(for: transcript, format: format),
            allowedFileExtensions: [format.fileExtension],
            initialDirectoryURL: didBeginSavedDirectoryAccess ? savedExportDirectory : nil
        )
        guard let url else { return }

        // 書き出し用のコピーに最新の編集内容を反映する（全文とセグメント字幕を同期）。
        if transcript.fullText != transcriptText {
            transcript.applyFullTextEdit(transcriptText)
        }
        transcript.updatedAt = Date()

        let exportService = self.exportService
        let fileAccess = self.fileAccess
        let systemActions = self.systemActions
        let textAtExport = transcriptText
        Task {
            do {
                try await offMainActor {
                    try exportService.write(transcript: transcript, format: format, to: url)
                }
                // 書き出し成功後にのみ保存済み状態を確定し、失敗時は未保存変更を保持する。
                // 非同期書き出し中にさらに編集された場合は、その編集を古いスナップショットで上書きしない。
                if transcriptText == textAtExport {
                    applyDocumentEvent(.commitExport(transcript))
                }
                fileAccess.saveLastExportDirectoryBookmark(for: url.deletingLastPathComponent())
                showToast(
                    String(
                        format: NSLocalizedString("保存しました: %@", comment: "Export completed toast"),
                        url.lastPathComponent
                    ),
                    action: (
                        label: NSLocalizedString("Finder で表示", comment: "Reveal in Finder toast action"),
                        handler: { [weak self] in
                            Task { @MainActor in
                                systemActions.revealFile(at: url)
                                self?.dismissToast()
                            }
                        }
                    )
                )
                AppLogger.info("Exported \(format.displayName) to \(url.lastPathComponent)", logger: AppLogger.export)
            } catch {
                handleError(error, context: .export(format))
            }
        }
    }

    private func defaultExportFilename(for transcript: Transcript, format: ExportFormat) -> String {
        let stem = URL(fileURLWithPath: transcript.sourceFileName).deletingPathExtension().lastPathComponent
        return "\(stem.isEmpty ? "transcript" : stem).\(format.fileExtension)"
    }

}
