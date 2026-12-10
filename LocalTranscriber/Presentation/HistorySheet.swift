import SwiftUI

struct HistorySheet: View {
    @Environment(\.dismiss) private var dismiss
    @StateObject private var searchModel: HistorySearchViewModel
    @State private var query: String = ""

    init(makeSearchModel: @escaping () -> HistorySearchViewModel) {
        _searchModel = StateObject(wrappedValue: makeSearchModel())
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
                List(searchModel.items) { item in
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
                }
                .accessibilityIdentifier(AccessibilityID.historyList)
            }
        }
        .padding(24)
        .frame(minWidth: 480, minHeight: 360)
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
