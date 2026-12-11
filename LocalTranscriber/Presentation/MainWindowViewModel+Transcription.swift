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
            vadEnabled: settings.vadEnabled
        )

        transcriptionTask = Task {
            do {
                var transcript = try await transcriber.transcribe(job) { update in
                    Task { @MainActor in
                        guard self.isActiveWorkflowOperation(.transcription, id: job.id) else { return }
                        self.applyProgressUpdate(update)
                    }
                }

                transcript = await Self.transcriptWithPlaybackSegments(
                    transcript,
                    audioURL: file.url,
                    durationLoader: audioDurationLoader
                )

                guard isActiveWorkflowOperation(.transcription, id: job.id) else { return }
                // エンコードと書き込みは MainActor 外で行うが、完了表示より前に
                // 保存完了を待つ（完了直後の終了で履歴・復旧データが失われないように）。
                let store = historyStore
                let historySaveFailed = await offMainActor { () -> Bool in
                    do {
                        try store.saveWithTemporary(transcript)
                        return false
                    } catch {
                        AppLogger.error(
                            "Failed to save transcript: \(error.localizedDescription)", logger: AppLogger.transcription)
                        return true
                    }
                }
                guard isActiveWorkflowOperation(.transcription, id: job.id) else { return }
                let presentedText =
                    TranscriptTextSanitizer.presentableText(from: transcript.fullText)
                    ?? TranscriptTextSanitizer.sanitize(transcript.fullText)
                // 未編集の完了直後を dirty と誤判定しないよう、表示する本文を基準にする。
                applyDocumentEvent(.completeTranscription(transcript, presentedText: presentedText))
                audioPlayer.load(url: file.url)
                if historySaveFailed {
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

            if applyWorkflowEvent(.finish(kind: .transcription, id: job.id)) == .finished {
                transcriptionTask = nil
                isPendingTranscriptionRestart = false
            }
        }
    }

    /// 文字起こしのみをキャンセルする（モデルDLは対象外）。
    func cancelTranscription() {
        let activeOperation = workflowState.activeOperation
        transcriptionTask?.cancel()
        transcriptionTask = nil
        guard let activeOperation,
            applyWorkflowEvent(.cancel(kind: .transcription, id: activeOperation.id)) == .cancelled
        else { return }
        Task { await transcriber.cancel(jobID: activeOperation.id) }

        applyDocumentEvent(.prepareTranscription)
        uiState = .idle
        progressDisplay = .idle()
        lastAnnouncedPhase = nil
    }

    private func applyProgressUpdate(_ update: TranscriptionProgressUpdate) {
        progressDisplay = TranscriptionProgressDisplay.from(update: update)

        if let presentable = progressDisplay.presentablePartialText {
            transcriptText = presentable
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

    private static func transcriptWithPlaybackSegments(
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
