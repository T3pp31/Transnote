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
    let onSelectedModelChanged: () -> Void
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
        onSelectedModelChanged: @escaping () -> Void,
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
        self.onSelectedModelChanged = onSelectedModelChanged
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

    private func refreshSelectedDiskUsage() {
        if let selected = settings.selectedModel {
            onRefreshDiskUsage(selected)
        }
    }

    private func sectionTitle(_ title: LocalizedStringKey) -> some View {
        Text(title)
            .font(.headline)
    }

    private func checkboxToggle(title: LocalizedStringKey, subtitle: LocalizedStringKey, isOn: Binding<Bool>)
        -> some View
    {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 2) {
                Text(title)
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
        }
        .toggleStyle(.checkbox)
        .onChange(of: isOn.wrappedValue) { _ in
            settings.persist()
        }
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
                .accessibilityIdentifier(AccessibilityID.settingsCloseButton)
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
                .accessibilityIdentifier(AccessibilityID.settingsFooterCloseButton)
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
        .onAppear(perform: refreshSelectedDiskUsage)
        .onChange(of: modelsRevision) { _ in
            refreshSelectedDiskUsage()
        }
    }

    private var settingsContent: some View {
        VStack(alignment: .leading, spacing: 24) {
            VStack(alignment: .leading, spacing: DesignTokens.Spacing.sectionSpacing) {
                VStack(alignment: .leading, spacing: DesignTokens.Spacing.compactSpacing) {
                    sectionTitle("文字起こしモデル")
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
                        refreshSelectedDiskUsage()
                        onSelectedModelChanged()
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
                            Text(String(format: NSLocalizedString("ライセンス: %@", comment: "Model license"), license))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if let source = selected.distributionSource {
                            Text(
                                String(
                                    format: NSLocalizedString("配布元: %@", comment: "Model distribution source"), source)
                            )
                            .font(.caption2)
                            .foregroundStyle(.secondary)
                        }
                        if let version = selected.modelVersion {
                            Text(String(format: NSLocalizedString("モデルバージョン: %@", comment: "Model version"), version))
                                .font(.caption2)
                                .foregroundStyle(.secondary)
                        }
                        if let usage = onDiskUsage(selected) {
                            Text(String(format: NSLocalizedString("使用中ディスク: %@", comment: "Model disk usage"), usage))
                                .font(.caption)
                                .foregroundStyle(.secondary)
                        }

                        if isModelDownloaded(selected) {
                            Button {
                                isConfirmingModelDelete = true
                            } label: {
                                Label("このモデルを削除", systemImage: "trash")
                            }
                            .buttonStyle(.bordered)
                            .disabled(isBusy)
                            .accessibilityLabel("選択中のモデルを削除")
                        } else {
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
                    }
                }

                VStack(alignment: .leading, spacing: DesignTokens.Spacing.compactSpacing) {
                    sectionTitle("文字起こし言語")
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
                sectionTitle("ストレージ管理")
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
                    title: NSLocalizedString("一時音声", comment: "Temporary audio storage category"),
                    category: .transientAudio,
                    appStorage: appStorage,
                    icon: "waveform",
                    isBusy: isBusy,
                    onCleared: nil
                )
            }

            checkboxToggle(
                title: "アップデートを自動確認",
                subtitle: "起動時に最新バージョンを確認します",
                isOn: $settings.updateCheckEnabled
            )

            VStack(alignment: .leading, spacing: DesignTokens.Spacing.compactSpacing) {
                sectionTitle("既定のエクスポート形式")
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

            checkboxToggle(
                title: "VAD（音声区間検出）",
                subtitle: "無音区間の幻聴を抑制します（WhisperKit 対応モデルのみ）",
                isOn: $settings.vadEnabled
            )
        }
    }
}
