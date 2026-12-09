import SwiftUI

struct SettingsView: View {
    // 設定編集画面は SwiftUI の監視・双方向 Binding と推奨モデル表示のため、具象設定を使う。
    @ObservedObject private var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    let isBusy: Bool
    let canDownloadSelectedModel: Bool
    let isModelDownloaded: (ModelOption) -> Bool
    let onDownloadSelectedModel: () -> Void
    let onDeleteSelectedModel: () -> Void
    let onDiskUsage: (ModelOption) -> String?
    let onRefreshDiskUsage: (ModelOption) -> Void
    let modelsRevision: Int
    let onModelsCleared: () -> Void
    let onImportsCleared: () -> Void
    let onCopyDiagnostics: () -> Void
    let appStorage: any AppStorageManaging

    init(
        settings: AppSettings,
        isBusy: Bool,
        canDownloadSelectedModel: Bool,
        isModelDownloaded: @escaping (ModelOption) -> Bool,
        onDownloadSelectedModel: @escaping () -> Void,
        onDeleteSelectedModel: @escaping () -> Void,
        onDiskUsage: @escaping (ModelOption) -> String?,
        onRefreshDiskUsage: @escaping (ModelOption) -> Void,
        modelsRevision: Int,
        onModelsCleared: @escaping () -> Void,
        onImportsCleared: @escaping () -> Void,
        onCopyDiagnostics: @escaping () -> Void,
        appStorage: any AppStorageManaging
    ) {
        _settings = ObservedObject(wrappedValue: settings)
        self.isBusy = isBusy
        self.canDownloadSelectedModel = canDownloadSelectedModel
        self.isModelDownloaded = isModelDownloaded
        self.onDownloadSelectedModel = onDownloadSelectedModel
        self.onDeleteSelectedModel = onDeleteSelectedModel
        self.onDiskUsage = onDiskUsage
        self.onRefreshDiskUsage = onRefreshDiskUsage
        self.modelsRevision = modelsRevision
        self.onModelsCleared = onModelsCleared
        self.onImportsCleared = onImportsCleared
        self.onCopyDiagnostics = onCopyDiagnostics
        self.appStorage = appStorage
    }

    @State private var isConfirmingModelDelete = false

    private func modelSizeSuffix(_ model: ModelOption) -> String {
        guard let bytes = model.downloadSizeBytes else { return "" }
        return "（" + ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file) + "）"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 24) {
            HStack {
                Text("設定")
                    .font(.title2.bold())
                Spacer()
                Button {
                    dismiss()
                } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(.secondary)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("設定を閉じる")
            }
            Text("各項目を選択した時点で自動保存されます。")
                .font(.caption)
                .foregroundStyle(.secondary)

            ScrollView {
                settingsContent
                    .frame(maxWidth: .infinity, alignment: .leading)
            }

            HStack {
                Button("診断情報をコピー", action: onCopyDiagnostics)
                .buttonStyle(.bordered)
                Spacer()
                Button("閉じる") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
            }
        }
        .padding(24)
        .frame(
            minWidth: 420,
            maxWidth: .infinity,
            minHeight: 300,
            idealHeight: DesignTokens.Layout.windowMinHeight,
            maxHeight: DesignTokens.Layout.windowMinHeight
        )
        .confirmationDialog(
            NSLocalizedString("モデルを削除しますか？", comment: "Delete model confirmation title"),
            isPresented: $isConfirmingModelDelete,
            titleVisibility: .visible
        ) {
            Button(
                NSLocalizedString("削除する", comment: "Delete model confirmation action"),
                role: .destructive
            ) {
                onDeleteSelectedModel()
            }
            Button(NSLocalizedString("キャンセル", comment: "Cancel"), role: .cancel) {}
        } message: {
            Text(
                NSLocalizedString(
                    "選択中のモデルファイルを削除します。必要な場合は再ダウンロードが必要です。",
                    comment: "Delete model confirmation message"
                )
            )
        }
        .onAppear {
            if let selected = settings.selectedModel {
                onRefreshDiskUsage(selected)
            }
        }
        .onChange(of: modelsRevision) { _ in
            if let selected = settings.selectedModel {
                onRefreshDiskUsage(selected)
            }
        }
    }

    private var settingsContent: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sectionSpacing) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.compactSpacing) {
                    Text("文字起こしモデル")
                        .font(.headline)
                    Picker("モデル", selection: $settings.selectedModelID) {
                        ForEach(settings.models) { model in
                            Label(
                                model.localizedDisplayName + modelSizeSuffix(model),
                                systemImage: isModelDownloaded(model)
                                    ? "checkmark.circle"
                                    : "arrow.down.circle"
                            )
                            .tag(model.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 300)
                    .disabled(isBusy)
                    .onChange(of: settings.selectedModelID) { _ in
                        settings.persist()
                        if let selected = settings.selectedModel {
                            onRefreshDiskUsage(selected)
                        }
                    }
                    Text("使用するWhisperモデルを選択します。モデルは別途ダウンロードが必要です。")
                        .font(.caption)
                        .foregroundStyle(.secondary)

                    if let recommended = settings.recommendedModel {
                        Text(
                            String(
                                format: NSLocalizedString(
                                    "おすすめモデル: %@",
                                    comment: "Recommended model label"
                                ),
                                recommended.displayName
                            )
                        )
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .padding(6)
                        .background(Color.accentColor.opacity(0.1), in: RoundedRectangle(cornerRadius: 6))
                    }

                    if let selected = settings.selectedModel {
                        if let license = selected.license {
                            Text("ライセンス: \(license)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if let source = selected.distributionSource {
                            Text("配布元: \(source)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if let version = selected.modelVersion {
                            Text("モデルバージョン: \(version)")
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if let usage = onDiskUsage(selected) {
                            Text("使用中ディスク: \(usage)")
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }
                    }

                    if let selectedModel = settings.selectedModel,
                       !isModelDownloaded(selectedModel) {
                        Button {
                            onDownloadSelectedModel()
                        } label: {
                            Label(
                                NSLocalizedString(
                                    "このモデルをダウンロード",
                                    comment: "Download selected model from settings"
                                ),
                                systemImage: "arrow.down.circle"
                            )
                        }
                        .buttonStyle(.borderedProminent)
                        .disabled(!canDownloadSelectedModel)
                        .accessibilityHint(
                            NSLocalizedString(
                                "選択中のモデルをダウンロードします",
                                comment: "Download selected model accessibility hint"
                            )
                        )
                    }

                    if let selected = settings.selectedModel,
                       isModelDownloaded(selected) {
                        Button {
                            isConfirmingModelDelete = true
                        } label: {
                            Label("このモデルを削除", systemImage: "trash")
                        }
                        .buttonStyle(.bordered)
                        .disabled(isBusy)
                        .accessibilityLabel("選択中のモデルを削除")
                    }
                }

                VStack(alignment: .leading, spacing: DesignTokens.Spacing.compactSpacing) {
                    Text("文字起こし言語")
                        .font(.headline)
                    Picker("言語", selection: $settings.selectedLanguageID) {
                        ForEach(settings.languages) { language in
                            Text(language.localizedDisplayName).tag(language.id)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 300)
                    .disabled(isBusy)
                    .onChange(of: settings.selectedLanguageID) { _ in
                        settings.persist()
                    }
                    Text("音声の言語を選択します。Autoは自動検出です。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.compactSpacing) {
                Text("ストレージ管理")
                    .font(.headline)
                StorageRow(
                    title: "Imports",
                    category: .imports,
                    appStorage: appStorage,
                    icon: "tray",
                    isBusy: isBusy,
                    onCleared: onImportsCleared
                )
                StorageRow(
                    title: "Models",
                    category: .models,
                    appStorage: appStorage,
                    icon: "internaldrive",
                    isBusy: isBusy,
                    modelsRevision: modelsRevision,
                    onCleared: onModelsCleared
                )
                StorageRow(
                    title: "一時音声",
                    category: .transientAudio,
                    appStorage: appStorage,
                    icon: "waveform",
                    isBusy: isBusy,
                    onCleared: nil
                )
            }

            Toggle(
                isOn: $settings.updateCheckEnabled
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("アップデートを自動確認")
                    Text("起動時に最新バージョンを確認します")

                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.checkbox)
            .onChange(of: settings.updateCheckEnabled) { _ in
                settings.persist()
            }

                VStack(alignment: .leading, spacing: DesignTokens.Spacing.compactSpacing) {
                    Text("既定のエクスポート形式")
                        .font(.headline)
                    Picker("形式", selection: $settings.defaultExportFormat) {
                        ForEach(ExportFormat.allCases) { format in
                            Text(format.displayName).tag(format)
                        }
                    }
                    .pickerStyle(.menu)
                    .frame(width: 200)
                    .onChange(of: settings.defaultExportFormat) { _ in
                        settings.persist()
                    }
                    Text("エクスポートメニューの初期表示に使用します。")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }

            Toggle(
                isOn: $settings.vadEnabled
            ) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("VAD（音声区間検出）")
                    Text("無音区間の幻聴を抑制します（WhisperKit 対応モデルのみ）")
                        .font(.caption)
                        .foregroundStyle(.secondary)
                }
            }
            .toggleStyle(.checkbox)
            .onChange(of: settings.vadEnabled) { _ in
                settings.persist()
            }
        }
    }
}
private struct StorageRow: View {
    let title: String
    let category: AppStorageCategory
    let appStorage: any AppStorageManaging
    let icon: String
    let isBusy: Bool
    var modelsRevision: Int = 0
    let onCleared: (() -> Void)?

    @State private var sizeState = StorageSizeState()
    @State private var isConfirmingClear = false

    var body: some View {
        HStack {
            Image(systemName: icon)
                .foregroundStyle(.secondary)
            Text(title)
            Spacer()
            Text(sizeState.sizeText)
                .font(.caption.monospacedDigit())
                .foregroundStyle(.secondary)
            Button("クリア") {
                isConfirmingClear = true
            }
            .buttonStyle(.bordered)
            .controlSize(.small)
            .disabled(isBusy || sizeState.isClearing || sizeState.isCalculating)
        }
        .confirmationDialog(
            "\(title)を空にしますか？",
            isPresented: $isConfirmingClear,
            titleVisibility: .visible
        ) {
            Button("削除する", role: .destructive) {
                clearDirectory()
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("この操作は元に戻せません。")
        }
        .onAppear {
            refreshSize()
        }
        .onChange(of: modelsRevision) { _ in
            refreshSize()
        }
    }

    @MainActor
    private func refreshSize() {
        guard let generation = sizeState.beginRefresh() else { return }
        // port は MainActor 外で実行されるため、await 後の反映だけが MainActor へ戻る。
        Task {
            let bytes = await appStorage.sizeBytes(of: category)
            sizeState.finishRefresh(bytes: bytes, generation: generation)
        }
    }

    @MainActor
    private func clearDirectory() {
        let generation = sizeState.beginClear()
        Task {
            let succeeded = await appStorage.clear(category)
            let bytes = succeeded ? await appStorage.sizeBytes(of: category) : 0
            sizeState.finishClear(
                succeeded: succeeded,
                bytes: bytes,
                generation: generation,
                onCleared: onCleared
            )
        }
    }
}

/// StorageRow が MainActor 上で更新する表示状態。完了順ではなく開始世代で結果を選ぶ。
struct StorageSizeState {
    private(set) var sizeText = "計算中…"
    private(set) var isCalculating = true
    private(set) var isClearing = false
    private var generation = 0

    mutating func beginRefresh() -> Int? {
        // クリア処理自身が削除後のサイズを測るため、途中の再計算は開始しない。
        guard !isClearing else { return nil }
        return beginCalculation()
    }

    mutating func finishRefresh(bytes: Int64, generation: Int) {
        guard generation == self.generation else { return }
        isCalculating = false
        sizeText = ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    mutating func beginClear() -> Int {
        isClearing = true
        // 確認ダイアログ表示中に始まった再計算も、この世代更新で無効にする。
        return beginCalculation()
    }

    @MainActor
    mutating func finishClear(
        succeeded: Bool,
        bytes: Int64,
        generation: Int,
        onCleared: (() -> Void)?
    ) {
        guard generation == self.generation else { return }
        isClearing = false
        isCalculating = false
        sizeText = succeeded
            ? ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
            : "削除できませんでした"
        if succeeded {
            onCleared?()
        }
    }

    private mutating func beginCalculation() -> Int {
        generation += 1
        isCalculating = true
        sizeText = "計算中…"
        return generation
    }
}
