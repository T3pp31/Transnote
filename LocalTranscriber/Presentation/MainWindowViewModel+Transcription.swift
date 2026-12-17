import SwiftUI

extension MainWindowViewModel {
    var canStartTranscription: Bool {
        startTranscriptionDisabledReason == nil
    }

    var startTranscriptionDisabledReason: String? {
        if isBusy {
            return NSLocalizedString("文字起こし処理中です", comment: "Transcription is busy")
        }
        if existingSelectedFile == nil {
            return NSLocalizedString("音声ファイルを選択してください", comment: "Select an audio file")
        }
        if settings.selectedModel == nil {
            return NSLocalizedString("モデルを選択してください", comment: "Select a model")
        }
        if let model = settings.selectedModel, !isModelDownloaded(model) {
            return NSLocalizedString("モデルをダウンロードしてください", comment: "Download the selected model")
        }
        return nil
    }

    func startTranscription() {
        startTranscription(replacingExistingResult: false)
    }

    func startTranscription(replacingExistingResult: Bool) {
        guard workflowState.isIdle else {
            presentBusyError()
            return
        }

        if (hasExistingResult || hasUnsavedChanges) && !replacingExistingResult {
            isPendingTranscriptionRestart = true
            confirmFileImport = true
            return
        }

        refreshSelectedFileAvailability()

        guard let file = selectedFile,
            let model = settings.selectedModel
        else {
            let message =
                AppError.invalidConfiguration.errorDescription
                ?? NSLocalizedString("アプリ設定が不正です。", comment: "Invalid configuration")
            presentCriticalError(
                title: NSLocalizedString("設定エラー", comment: "Configuration error title"),
                message: message
            )
            return
        }

        guard isSelectedFileAvailable else {
            handleError(AppError.fileNotFound, context: .general)
            return
        }

        guard isModelDownloaded(model) else {
            let message =
                AppError.modelNotDownloaded(model.localizedDisplayName).errorDescription
                ?? NSLocalizedString(
                    "モデルがダウンロードされていません。",
                    comment: "Model is not downloaded"
                )
            presentInlineError(
                title: NSLocalizedString("モデル未ダウンロード", comment: "Model not downloaded title"),
                message: message,
                canRetry: false,
                action: nil
            )
            return
        }

        let transcriptionOperationID = UUID()
        guard applyWorkflowEvent(.start(kind: .transcription, id: transcriptionOperationID)) == .started else {
            presentBusyError()
            return
        }
        currentTranscriptionID = transcriptionOperationID

        settings.persist()
        clearErrors()
        stopPlayback()
        applyDocumentEvent(.prepareTranscription)
        uiState = .preparing
        progressDisplay = TranscriptionProgressDisplay.from(
            update: .make(phase: .initializing, fraction: 0, modelDisplayName: model.localizedDisplayName)
        )
        lastAnnouncedPhase = nil

        let job = TranscriptionJob(
            id: transcriptionOperationID,
            audioFileURL: file.url,
            sourceFileName: file.fileName,
            modelID: model.id,
            whisperKitModelName: model.whisperKitModelName,
            modelDisplayName: model.localizedDisplayName,
            languageID: settings.selectedLanguageID,
            vadEnabled: settings.vadEnabled,
            concurrentWorkerCount: appConfig.transcriptionConcurrentWorkerCount,
            temperatureFallbackCount: appConfig.transcriptionTemperatureFallbackCount
        )
        let progressThrottler = ProgressUpdateThrottler(
            intervalNanoseconds: appConfig.progressUpdateThrottleNanoseconds
        )

        transcriptionTask = Task {
            do {
                await startupCleanup()
                try Task.checkCancellation()
                let transcript = try await transcriber.transcribe(job) { update in
                    guard progressThrottler.shouldForward(update) else { return }
                    Task { @MainActor in
                        guard self.isActiveWorkflowOperation(.transcription, id: job.id) else { return }
                        self.applyProgressUpdate(update)
                    }
                }

                let presentedTranscript = await Self.presentedTranscript(
                    from: transcript,
                    audioURL: file.url,
                    durationLoader: audioDurationLoader
                )

                guard isActiveWorkflowOperation(.transcription, id: job.id) else { return }
                // エンコードと書き込みは MainActor 外で行うが、完了表示より前に
                // 保存完了を待つ（完了直後の終了で履歴・復旧データが失われないように）。
                let store = historyStore
                let historySaveResult = await offMainActor { () -> Result<Void, Error> in
                    do {
                        try store.saveWithTemporary(presentedTranscript)
                        return .success(())
                    } catch {
                        return .failure(error)
                    }
                }
                guard isActiveWorkflowOperation(.transcription, id: job.id) else { return }
                // 未編集の完了直後を dirty と誤判定しないよう、表示用に整えた Transcript の全文を基準にする。
                applyDocumentEvent(.completeTranscription(presentedTranscript))
                audioPlayer.load(url: file.url)
                if case .failure(let saveError) = historySaveResult {
                    presentHistorySaveError(saveError)
                } else {
                    uiState = .done
                    progressDisplay = .done()
                    announcePhaseIfNeeded(.finished)
                }
                refreshModelAvailability()
                AppLogger.info("Transcription completed for \(file.fileName)", logger: AppLogger.transcription)
            } catch {
                if isActiveWorkflowOperation(.transcription, id: job.id), !Task.isCancelled {
                    applyDocumentEvent(.prepareTranscription)
                    progressDisplay = .idle()
                    handleError(error, context: .transcription)
                }
            }

            if currentTranscriptionID == job.id {
                currentTranscriptionID = nil
            }
            if applyWorkflowEvent(.finish(kind: .transcription, id: job.id)) == .finished {
                transcriptionTask = nil
                isPendingTranscriptionRestart = false
            }
        }
    }

    /// 文字起こしのみをキャンセルする（モデルDLは対象外）。
    func cancelTranscription() {
        let operationID = currentTranscriptionID
        transcriptionTask?.cancel()
        transcriptionTask = nil
        currentTranscriptionID = nil
        guard let operationID,
            applyWorkflowEvent(.cancel(kind: .transcription, id: operationID)) == .cancelled
        else { return }
        Task { await transcriber.cancel(jobID: operationID) }

        let hasCompletedTranscript = currentTranscript != nil
        if !hasCompletedTranscript {
            applyDocumentEvent(.prepareTranscription)
        }
        uiState = hasCompletedTranscript ? .done : .idle
        progressDisplay = hasCompletedTranscript ? .done() : .idle()
        lastAnnouncedPhase = nil
    }

    private func presentHistorySaveError(_ error: Error) {
        AppLogger.error(
            "Failed to save transcript: \(error.localizedDescription)", logger: AppLogger.transcription)
        let message = NSLocalizedString(
            "文字起こし結果を履歴に保存できませんでした。結果は画面上で確認できますが、アプリを終了する前にコピーまたはエクスポートしてください。",
            comment: "Transcript history save failure"
        )
        uiState = .error(message)
        progressDisplay = .idle()
        presentInlineError(
            title: NSLocalizedString("履歴保存エラー", comment: "History save error title"),
            message: message,
            canRetry: false,
            action: nil,
            preserveUIState: true
        )
        AccessibilityNotification.Announcement(message).post()
    }

    private func applyProgressUpdate(_ update: TranscriptionProgressUpdate) {
        progressDisplay = TranscriptionProgressDisplay.from(update: update)

        if let presentable = progressDisplay.presentablePartialText {
            applyDocumentEvent(.setPartialTranscriptText(presentable))
        }

        switch update.phase {
        case .transcribing, .convertingAudio:
            uiState = .transcribing
        case .loadingModel, .initializing:
            uiState = .preparing
        case .finished:
            break
        case .downloadingModel:
            break
        }

        announcePhaseIfNeeded(update.phase)
    }

    /// 完了した文字起こしを表示・保存用に整える（空白セグメント除去・再生用セグメント補完・全文サニタイズ）。
    /// 全セグメント走査と全文サニタイズはセグメント数・文字数に比例するため、nonisolated async として
    /// MainActor 外で実行し、Sendable な `Transcript` だけを呼び出し元へ返す。
    nonisolated static func presentedTranscript(
        from transcript: Transcript,
        audioURL: URL,
        durationLoader: any AudioDurationLoading
    ) async -> Transcript {
        var presented = await transcriptWithPlaybackSegments(
            transcript,
            audioURL: audioURL,
            durationLoader: durationLoader
        )
        let presentedText =
            TranscriptTextSanitizer.presentableText(from: presented.fullText)
            ?? TranscriptTextSanitizer.sanitize(presented.fullText)
        presented.applyFullTextEdit(presentedText)
        return presented
    }

    nonisolated private static func transcriptWithPlaybackSegments(
        _ transcript: Transcript,
        audioURL: URL,
        durationLoader: any AudioDurationLoading
    ) async -> Transcript {
        let segments = transcript.segments.filter {
            !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }

        guard segments.isEmpty,
            !transcript.fullText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        else {
            var updated = transcript
            updated.segments = segments
            return updated
        }

        guard let duration = try? await durationLoader.duration(of: audioURL),
            duration > 0
        else {
            return transcript
        }

        var updated = transcript
        updated.segments = [
            TranscriptSegment(
                startTime: 0,
                endTime: duration,
                text: transcript.fullText
            )
        ]
        return updated
    }

}
