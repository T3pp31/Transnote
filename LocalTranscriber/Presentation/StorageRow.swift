import SwiftUI

struct StorageRow: View {
    let title: String
    let category: AppStorageCategory
    let appStorage: any AppStorageManaging
    let icon: String
    let isBusy: Bool
    var modelsRevision: Int = 0
    let onCleared: (() -> Void)?

    @State private var sizeState = StorageSizeState()
    @State private var sizeTask: Task<Void, Never>?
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
            String(
                format: NSLocalizedString("%@を空にしますか？", comment: "Clear storage confirmation title"),
                title
            ),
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
        .onDisappear {
            sizeTask?.cancel()
        }
    }

    @MainActor
    private func refreshSize() {
        guard let generation = sizeState.beginRefresh() else { return }
        sizeTask?.cancel()
        // port は MainActor 外で実行されるため、await 後の反映だけが MainActor へ戻る。
        sizeTask = Task {
            guard let bytes = await appStorage.sizeBytes(of: category) else { return }
            sizeState.finishRefresh(bytes: bytes, generation: generation)
        }
    }

    @MainActor
    private func clearDirectory() {
        sizeTask?.cancel()
        let generation = sizeState.beginClear()
        // 削除はユーザーが確認した操作なので、サイズ再計算のキャンセルに巻き込まない。
        Task {
            let succeeded = await appStorage.clear(category)
            var bytes: Int64 = 0
            if succeeded {
                guard let measuredBytes = await appStorage.sizeBytes(of: category) else { return }
                bytes = measuredBytes
            }
            sizeState.finishClear(
                succeeded: succeeded,
                bytes: bytes,
                generation: generation,
                onCleared: onCleared
            )
        }
    }
}
