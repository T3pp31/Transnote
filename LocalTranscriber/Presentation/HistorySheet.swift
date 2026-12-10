import SwiftUI

struct HistorySheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var searchModel: HistorySearchViewModel
    @State private var query: String = ""
    @State private var pendingRestoreTranscript: Transcript?

    let needsRestoreConfirmation: Bool
    let onRestore: (Transcript) -> Void

    init(
        makeSearchModel: @escaping () -> HistorySearchViewModel,
        needsRestoreConfirmation: Bool,
        onRestore: @escaping (Transcript) -> Void
    ) {
        _searchModel = StateObject(wrappedValue: makeSearchModel())
        self.needsRestoreConfirmation = needsRestoreConfirmation
        self.onRestore = onRestore
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 16) {
            HStack {
                Text("文字起こし履歴")
                    .font(.title2.bold())
                Spacer()
                Button("閉じる") {
                    dismiss()
                }
                .keyboardShortcut(.cancelAction)
                .accessibilityIdentifier(AccessibilityID.historyCloseButton)
            }

            TextField("全文・ファイル名で検索", text: $query)
                .textFieldStyle(.roundedBorder)
                .accessibilityIdentifier(AccessibilityID.historySearchField)

            if searchModel.showsEmptyState {
                Text(HistorySheetEmptyState.message(for: query))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 40)
            } else if searchModel.items.isEmpty {
                ProgressView()
                    .controlSize(.small)
                    .frame(maxWidth: .infinity, alignment: .center)
                    .padding(.top, 40)
            } else {
                List {
                    ForEach(searchModel.items.indices, id: \.self) { index in
                        let item = searchModel.items[index]
                        HStack(alignment: .top, spacing: 12) {
                            VStack(alignment: .leading, spacing: 4) {
                                Text(item.sourceFileName)
                                    .font(.headline)
                                HStack(spacing: 8) {
                                    Text(item.createdAt.formatted(date: .abbreviated, time: .shortened))
                                        .font(.caption)
                                        .foregroundStyle(.secondary)
                                    if let language = item.language {
                                        Text(language)
                                            .font(.caption)
                                            .foregroundStyle(.secondary)
                                    }
                                }
                                Text(item.fullText)
                                    .font(.callout)
                                    .lineLimit(3)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)

                            Button("復元") {
                                if needsRestoreConfirmation {
                                    pendingRestoreTranscript = item
                                } else {
                                    onRestore(item)
                                }
                            }
                            .buttonStyle(.borderless)
                            .controlSize(.small)
                            .accessibilityLabel("この履歴を復元")
                            .accessibilityIdentifier(AccessibilityID.historyRestoreButton(index: index))
                        }
                    }
                }
                .accessibilityIdentifier(AccessibilityID.historyList)
            }
        }
        .padding(24)
        .frame(minWidth: 480, minHeight: 360)
        .confirmationDialog(
            "文字起こし結果を置き換えますか？",
            isPresented: Binding(
                get: { pendingRestoreTranscript != nil },
                set: { if !$0 { pendingRestoreTranscript = nil } }
            ),
            titleVisibility: .visible
        ) {
            Button("置き換える", role: .destructive) {
                if let transcript = pendingRestoreTranscript {
                    onRestore(transcript)
                }
                pendingRestoreTranscript = nil
            }
            Button("キャンセル", role: .cancel) {}
        } message: {
            Text("現在表示中の内容は、選択した履歴で置き換えられます。")
        }
        .task(id: query) {
            await searchModel.search(query: query)
        }
    }
}

enum HistorySheetEmptyState {
    static func message(for query: String) -> String {
        if query.isEmpty {
            return NSLocalizedString(
                "履歴はまだありません。",
                comment: "No transcription history yet"
            )
        }
        return NSLocalizedString(
            "該当する履歴がありません。",
            comment: "No matching history search results"
        )
    }
}
