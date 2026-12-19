import SwiftUI

extension MainWindowViewModel {
    /// テスト専用: モデルダウンロード中の状態をシミュレートする。
    /// 本番コードでは使用しない（状態機械の整合性を保つため）。
    func simulateModelDownloadForTesting() {
        let effect = applyWorkflowEvent(.start(kind: .modelDownload, id: UUID()))
        guard effect == .started else { return }
        uiState = .preparing
        progressDisplay = TranscriptionProgressDisplay.from(update: .make(phase: .downloadingModel, fraction: 0))
    }

    var canDownloadSelectedModel: Bool {
        guard !isBusy,
            let model = settings.selectedModel
        else {
            return false
        }
        return !isModelDownloaded(model)
    }

    var modelDownloadDisabledReason: String? {
        if isBusy {
            return NSLocalizedString("処理中です", comment: "Operation in progress")
        }
        if settings.selectedModel == nil {
            return NSLocalizedString("モデルを選択してください", comment: "Select a model")
        }
        return nil
    }

    var shouldShowModelDownloadButton: Bool {
        guard let model = settings.selectedModel else {
            return false
        }
        return !isModelDownloaded(model)
    }

    var modelDownloadGuidance: String? {
        shouldShowModelDownloadButton
            ? NSLocalizedString(
                "初回はモデルのダウンロードが必要です（音声は端末内で処理し、通信はダウンロード時のみ）",
                comment: "Model download onboarding guidance"
            )
            : nil
    }

    func refreshModelAvailability() {
        downloadedModelIDs = Self.downloadedModelIDs(models: settings.models, availability: modelAvailability)
        invalidateModelDiskUsageCache()
    }

    nonisolated private static func downloadedModelIDs(
        models: [ModelOption],
        availability: any ModelAvailabilityChecking
    ) -> Set<String> {
        Set(
            models
                .filter { availability.isDownloaded(whisperKitModelName: $0.whisperKitModelName) }
                .map(\.id)
        )
    }

    private func invalidateModelDiskUsageCache() {
        modelDiskUsageGeneration += 1
        modelDiskUsageTask?.cancel()
        modelDiskUsageTask = nil
        modelDiskUsageByID.removeAll()
    }

    func isModelDownloaded(_ model: ModelOption) -> Bool {
        downloadedModelIDs.contains(model.id)
    }

    /// 選択中モデルをバックグラウンドで事前ロードし、文字起こし開始時の CoreML 初期化待ちを減らす。
    /// 事前ロード自体はバックグラウンド最適化なので、失敗してもユーザーへは出さず開始時の通常ロードへ任せる。
    func prewarmSelectedModelIfNeeded() {
        guard workflowState.isIdle,
            let model = settings.selectedModel,
            isModelDownloaded(model)
        else { return }

        modelPrewarmTask?.cancel()
        let transcriber = transcriber
        modelPrewarmTask = Task(priority: .utility) {
            await transcriber.prewarmModel(
                modelName: model.whisperKitModelName,
                modelDisplayName: model.localizedDisplayName
            )
        }
    }

    /// 選択中モデルがダウンロード済みの場合に削除する。再帰削除は MainActor 外で行い、完了まで他操作を抑止する。
    func deleteSelectedModel() {
        let deletionID = UUID()
        guard let model = settings.selectedModel,
            isModelDownloaded(model),
            applyWorkflowEvent(.start(kind: .modelDeletion, id: deletionID)) == .started
        else { return }

        let service = modelDownloadService
        Task {
            do {
                let models = settings.models
                let availability = modelAvailability
                try await offMainActor {
                    try service.deleteModel(whisperKitModelName: model.whisperKitModelName)
                }
                let downloadedIDs = await offMainActor {
                    Self.downloadedModelIDs(models: models, availability: availability)
                }
                downloadedModelIDs = downloadedIDs
                invalidateModelDiskUsageCache()
                showToast(
                    String(
                        format: NSLocalizedString("モデル「%@」を削除しました", comment: "Model deleted toast"),
                        model.displayName
                    )
                )
            } catch {
                // 削除は進捗表示を持たない補助操作なので、失敗で既存の完了表示を待機状態へ戻さない。
                handleError(error, context: .general, preserveUIState: true)
            }
            _ = applyWorkflowEvent(.finish(kind: .modelDeletion, id: deletionID))
        }
    }

    /// モデルの使用ディスク容量のキャッシュ済み表示テキストを返す。未ダウンロードまたは未算出の場合は nil。
    func modelDiskUsageText(_ model: ModelOption) -> String? {
        guard isModelDownloaded(model) else { return nil }
        return modelDiskUsageByID[model.id]
    }

    /// 指定モデルのディスク使用量をバックグラウンドで再計算し、表示用キャッシュを更新する。
    func refreshModelDiskUsage(for model: ModelOption) {
        guard isModelDownloaded(model) else {
            modelDiskUsageByID.removeValue(forKey: model.id)
            return
        }
        modelDiskUsageGeneration += 1
        let generation = modelDiskUsageGeneration
        let modelID = model.id
        let modelName = model.whisperKitModelName
        let availability = modelAvailability
        modelDiskUsageTask?.cancel()
        modelDiskUsageTask = Task(priority: .utility) { [weak self] in
            let bytes = await offMainActor {
                availability.diskUsage(whisperKitModelName: modelName)
            }
            guard let self,
                !Task.isCancelled,
                self.modelDiskUsageGeneration == generation,
                self.downloadedModelIDs.contains(modelID)
            else {
                return
            }
            self.modelDiskUsageByID[modelID] = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            self.modelDiskUsageTask = nil
        }
    }

    func modelDownloadSuccessToastMessage() -> String {
        if selectedFile != nil {
            return NSLocalizedString(
                "モデルのダウンロードが完了しました。文字起こしを開始できます。",
                comment: "Model download success toast when file is selected"
            )
        }
        return NSLocalizedString(
            "モデルのダウンロードが完了しました。音声ファイルを選択してください。",
            comment: "Model download success toast when no file is selected"
        )
    }

    func downloadSelectedModel() {
        let downloadID = UUID()
        guard let model = settings.selectedModel,
            canDownloadSelectedModel,
            applyWorkflowEvent(.start(kind: .modelDownload, id: downloadID)) == .started
        else {
            return
        }
        currentModelDownloadID = downloadID

        clearErrors()
        uiState = .preparing
        progressDisplay = TranscriptionProgressDisplay.from(
            update: .make(phase: .downloadingModel, fraction: 0, modelDisplayName: model.localizedDisplayName)
        )
        lastAnnouncedPhase = nil

        modelDownloadTask = Task {
            var downloadSucceeded = false
            do {
                _ = try await modelDownloadService.downloadIfNeeded(
                    whisperKitModelName: model.whisperKitModelName,
                    modelDisplayName: model.localizedDisplayName
                ) { update in
                    Task { @MainActor in
                        guard self.isActiveWorkflowOperation(.modelDownload, id: downloadID) else { return }
                        self.applyModelDownloadProgress(update)
                    }
                }

                refreshModelAvailability()
                if isActiveWorkflowOperation(.modelDownload, id: downloadID) {
                    restoreIdleOrDoneState()
                    announcePhaseIfNeeded(.finished)
                    showToast(modelDownloadSuccessToastMessage())
                    AppLogger.info("Model download completed: \(model.displayName)", logger: AppLogger.transcription)
                    downloadSucceeded = true
                }
            } catch {
                if isActiveWorkflowOperation(.modelDownload, id: downloadID), !Task.isCancelled {
                    let hasResult = hasTranscript
                    handleError(error, context: .modelDownload)
                    if hasResult {
                        uiState = .done
                        progressDisplay = .done()
                    }
                }
            }

            if currentModelDownloadID == downloadID {
                currentModelDownloadID = nil
            }
            if applyWorkflowEvent(.finish(kind: .modelDownload, id: downloadID)) == .finished {
                modelDownloadTask = nil
                if downloadSucceeded {
                    prewarmSelectedModelIfNeeded()
                }
            }
        }
    }

    /// モデルダウンロードのみをキャンセルする（文字起こしは対象外）。
    func cancelModelDownload() {
        let operationID = currentModelDownloadID
        modelDownloadTask?.cancel()
        modelDownloadTask = nil
        currentModelDownloadID = nil
        guard let operationID,
            applyWorkflowEvent(.cancel(kind: .modelDownload, id: operationID)) == .cancelled
        else { return }
        restoreIdleOrDoneState()
        lastAnnouncedPhase = nil
        AccessibilityNotification.Announcement(
            NSLocalizedString("処理をキャンセルしました。", comment: "Accessibility announcement for cancellation")
        ).post()
    }

    private func applyModelDownloadProgress(_ update: TranscriptionProgressUpdate) {
        progressDisplay = TranscriptionProgressDisplay.from(update: update)
        uiState = .preparing
        announcePhaseIfNeeded(update.phase)
    }

}
