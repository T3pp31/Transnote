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
        // 連続実行時は古い書き出しの完了通知を残さない。実ファイルI/O自体は中断できないため、
        // キャンセルされた task は書き出し後に状態確定・toast・エラー表示を行わない。
        exportTask?.cancel()
        let exportID = UUID()
        currentExportID = exportID
        exportTask = Task {
            defer {
                if currentExportID == exportID {
                    currentExportID = nil
                    exportTask = nil
                }
            }
            do {
                try await offMainActor {
                    try exportService.write(transcript: transcript, format: format, to: url)
                }
                try Task.checkCancellation()
                // 書き出し成功後にのみ保存済み状態を確定し、失敗時は未保存変更を保持する。
                // 非同期書き出し中に編集または文書切り替えがあった場合は、古いスナップショットで上書きしない。
                if currentTranscript?.id == transcript.id, transcriptText == textAtExport {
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
            } catch is CancellationError {
                // 新しいエクスポートへ置き換えられた古い書き出しは通知しない。
            } catch {
                if !Task.isCancelled {
                    handleError(error, context: .export(format))
                }
            }
        }
    }

    private func defaultExportFilename(for transcript: Transcript, format: ExportFormat) -> String {
        let stem = URL(fileURLWithPath: transcript.sourceFileName).deletingPathExtension().lastPathComponent
        return "\(stem.isEmpty ? "transcript" : stem).\(format.fileExtension)"
    }

}
