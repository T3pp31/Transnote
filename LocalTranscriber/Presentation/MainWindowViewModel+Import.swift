import SwiftUI

extension MainWindowViewModel {
    func selectFile(url: URL, preferredFileName: String? = nil, cleanupOnCancelURL: URL? = nil) {
        // 文字起こし・モデルダウンロード中のファイル差し替えは禁止する。
        guard !isBusy else {
            AppLogger.info("File selection ignored while busy", logger: AppLogger.fileAccess)
            return
        }

        clearErrors()

        if hasExistingResult || hasUnsavedChanges {
            pendingFileImport = (url, preferredFileName, cleanupOnCancelURL)
            confirmFileImport = true
            return
        }

        applyFileImport(url: url, preferredFileName: preferredFileName)
    }

    func applyPendingFileImport() {
        let shouldStartTranscription = isPendingTranscriptionRestart
        let pending = pendingFileImport
        clearPendingFileImport()
        if let pending {
            // インポート失敗・キャンセル時に旧ファイルへ再文字起こししないよう、
            // 非同期インポートの成功後にのみ文字起こしを開始する。
            applyFileImport(
                url: pending.url,
                preferredFileName: pending.preferredFileName,
                startTranscriptionAfterImport: shouldStartTranscription
            )
            return
        }
        if shouldStartTranscription {
            startTranscription(replacingExistingResult: true)
        }
    }

    func cancelPendingFileImport() {
        let pending = pendingFileImport
        clearPendingFileImport()
        guard let pending, let cleanupURL = pending.cleanupOnCancelURL,
            isSameFile(cleanupURL, pending.url), isSandboxImportCopy(cleanupURL)
        else { return }
        try? audioImportService.removeFileIfExists(cleanupURL)
    }

    private func clearPendingFileImport() {
        confirmFileImport = false
        pendingFileImport = nil
        isPendingTranscriptionRestart = false
    }

    /// 進行中のファイル取り込みをキャンセルし、直前の選択状態・結果を保持する。
    func cancelFileImport() {
        let operationID = currentImportID
        importTask?.cancel()
        importTask = nil
        currentImportID = nil
        guard let operationID,
            applyWorkflowEvent(.cancel(kind: .importing, id: operationID)) == .cancelled
        else { return }
        uiState = hasTranscript ? .done : .idle
        progressDisplay = hasTranscript ? .done() : .idle()
    }

    private func applyFileImport(
        url: URL,
        preferredFileName: String?,
        startTranscriptionAfterImport: Bool = false
    ) {
        let importID = UUID()
        guard applyWorkflowEvent(.start(kind: .importing, id: importID)) == .started else {
            AppLogger.info("File import ignored while another operation is active", logger: AppLogger.fileAccess)
            return
        }
        currentImportID = importID

        let previousUIState = uiState
        let previousProgressDisplay = progressDisplay
        uiState = .preparing
        progressDisplay = TranscriptionProgressDisplay.from(
            update: .make(phase: .convertingAudio, fraction: 0)
        )

        let importService = audioImportService
        let fileService = audioFileService
        let supportedExtensions = settings.supportedExtensions

        importTask = Task {
            do {
                let outcome = try await offMainActor { () throws -> (info: AudioFileInfo, createdCopy: URL?) in
                    try Task.checkCancellation()
                    let resolvedPreferredFileName =
                        preferredFileName
                        ?? Self.preferredImportFileName(for: url, supportedExtensions: supportedExtensions)
                    let importedURL = try importService.importFile(
                        from: url,
                        preferredFileName: resolvedPreferredFileName
                    )
                    let createdCopy =
                        importedURL.standardizedFileURL != url.standardizedFileURL
                        ? importedURL
                        : nil
                    do {
                        try Task.checkCancellation()
                        let info = try fileService.validate(
                            url: importedURL,
                            preferredFileName: resolvedPreferredFileName
                        )
                        return (info, createdCopy)
                    } catch {
                        if let createdCopy {
                            try? importService.removeFileIfExists(createdCopy)
                        }
                        throw error
                    }
                }

                guard isActiveWorkflowOperation(.importing, id: importID), !Task.isCancelled else {
                    if let createdCopy = outcome.createdCopy {
                        try? importService.removeFileIfExists(createdCopy)
                    }
                    return
                }

                removePreviousSandboxCopyIfNeeded(retaining: outcome.info.url)
                stopPlayback()
                applyDocumentEvent(.resetForNewContent)
                selectedFile = outcome.info
                uiState = .idle
                progressDisplay = .idle()
                if currentImportID == importID {
                    currentImportID = nil
                }
                if applyWorkflowEvent(.finish(kind: .importing, id: importID)) == .finished {
                    importTask = nil
                }

                if startTranscriptionAfterImport {
                    startTranscription(replacingExistingResult: true)
                }
            } catch {
                if currentImportID == importID {
                    currentImportID = nil
                }
                guard applyWorkflowEvent(.finish(kind: .importing, id: importID)) == .finished else { return }
                importTask = nil

                if Task.isCancelled || error is CancellationError {
                    uiState = previousUIState
                    progressDisplay = previousProgressDisplay
                } else {
                    uiState = previousUIState
                    progressDisplay = previousProgressDisplay
                    handleError(
                        error,
                        context: .fileImport(url: url, preferredFileName: preferredFileName),
                        preserveUIState: true
                    )
                }
            }
        }
    }

    private func isSandboxImportCopy(_ url: URL) -> Bool {
        let importsPath = audioImportService.importsRoot.resolvingSymlinksInPath().standardizedFileURL.path
        let path = url.resolvingSymlinksInPath().standardizedFileURL.path
        return path.hasPrefix(importsPath + "/")
    }

    /// ファイル差し替え時に、Imports/ 内に残った旧 sandbox コピーを削除する。
    /// 削除対象は薄い sandbox コピー（audioImportService.importsRoot 配下）のみに限定する。
    private func removePreviousSandboxCopyIfNeeded(retaining newURL: URL) {
        guard let previousURL = selectedFile?.url else { return }
        if isSameFile(previousURL, newURL) {
            return
        }
        let importsPath = audioImportService.importsRoot.resolvingSymlinksInPath().standardizedFileURL.path
        let previousPath = previousURL.resolvingSymlinksInPath().standardizedFileURL.path
        guard previousPath.hasPrefix(importsPath + "/"),
            fileExistsChecker(previousPath)
        else {
            return
        }
        do {
            try audioImportService.removeFileIfExists(previousURL)
            AppLogger.info(
                "Removed previous sandbox copy: \(previousURL.lastPathComponent)",
                logger: AppLogger.fileAccess
            )
        } catch {
            AppLogger.error(
                "Failed to remove previous sandbox copy: \(previousURL.lastPathComponent)",
                logger: AppLogger.fileAccess
            )
        }
    }

    private func isSameFile(_ lhs: URL, _ rhs: URL) -> Bool {
        let resolvedLHS = lhs.resolvingSymlinksInPath()
        let resolvedRHS = rhs.resolvingSymlinksInPath()
        guard
            let lhsID = try? resolvedLHS.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier,
            let rhsID = try? resolvedRHS.resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier
        else {
            return resolvedLHS.standardizedFileURL == resolvedRHS.standardizedFileURL
        }
        return lhsID.isEqual(rhsID)
    }

    private nonisolated static func preferredImportFileName(
        for url: URL,
        supportedExtensions: [String]
    ) -> String? {
        let resolvedName = AudioFileNameResolver.resolve(sourceURL: url)
        guard resolvedName != url.lastPathComponent else {
            return nil
        }
        guard
            DropImportService.hasSupportedExtension(
                resolvedName,
                supportedExtensions: supportedExtensions
            )
        else {
            return nil
        }
        return resolvedName
    }

    /// Imports のクリア後に、削除済みの sandbox コピーを参照し続けないようにする。
    func handleImportsCleared() {
        guard let file = selectedFile,
            file.url.standardizedFileURL.path.hasPrefix(
                audioImportService.importsRoot.standardizedFileURL.path + "/"
            )
        else { return }
        stopPlayback()
        selectedFile = nil
    }

}
