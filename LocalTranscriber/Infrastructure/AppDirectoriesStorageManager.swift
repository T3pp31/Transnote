import Foundation

/// AppDirectories 上の容量計測とクリアを行う Infrastructure adapter。
/// いずれの操作も MainActor に隔離しないため、呼び出し側は await するだけで cooperative pool 上で実行される。
struct AppDirectoriesStorageManager: AppStorageManaging {

    func sizeBytes(of category: AppStorageCategory) async -> Int64? {
        guard !Task.isCancelled else { return nil }
        return AppDirectories.directorySize(of: directory(for: category))
    }

    func clear(_ category: AppStorageCategory) async -> Bool {
        AppDirectories.clearDirectory(directory(for: category))
    }

    private func directory(for category: AppStorageCategory) -> URL {
        switch category {
        case .imports:
            return AppDirectories.importsDirectory
        case .models:
            return AppDirectories.modelsDirectory
        case .transientAudio:
            return AppDirectories.transientAudioDirectory
        }
    }
}
