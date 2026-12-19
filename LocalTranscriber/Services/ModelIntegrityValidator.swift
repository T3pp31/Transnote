import CryptoKit
import Foundation

enum ModelIntegrityError: Error, Equatable {
    case unsupportedModel(String)
    case unexpectedFolder(expected: String, actual: String)
    case missingFile(String)
    case unexpectedFile(String)
    case hashMismatch(String)
    case symbolicLink(String)
}

extension ModelIntegrityError: LocalizedError {
    var errorDescription: String? {
        switch self {
        case .unsupportedModel(let variant):
            return "整合性マニフェストにないモデルです: \(variant)"
        case .unexpectedFolder(let expected, let actual):
            return "モデルフォルダ名が一致しません（expected: \(expected), actual: \(actual)）"
        case .missingFile(let path):
            return "モデルファイルが不足しています: \(path)"
        case .unexpectedFile(let path):
            return "マニフェストにないモデルファイルがあります: \(path)"
        case .hashMismatch(let path):
            return "モデルファイルの SHA256 が一致しません: \(path)"
        case .symbolicLink(let path):
            return "モデルファイルに symbolic link は使用できません: \(path)"
        }
    }
}

/// Hugging Face の mutable な `main` から取得されるファイルを、ピン留めしたリビジョンの
/// SHA256 マニフェストと照合する。新規取得時と、キャッシュ済みモデルをロードする前に適用する。
enum ModelIntegrityValidator {
    static func validateAsync(
        whisperKitModelName: String,
        downloadedFolder: URL
    ) async throws {
        // nonisolated async 関数なので、await した時点で呼び出し側の actor を離れる。
        // ファイル構成検証に続けて、大きなモデルファイルの SHA256 を structured concurrency で並列化する。
        try Task.checkCancellation()
        let input = try validationInput(
            whisperKitModelName: whisperKitModelName,
            downloadedFolder: downloadedFolder
        )
        try await withThrowingTaskGroup(of: Void.self) { group in
            for (relativePath, expectedSHA256) in input.manifestFiles {
                guard let fileURL = input.actualFiles[relativePath] else {
                    throw ModelIntegrityError.missingFile(relativePath)
                }
                group.addTask {
                    let actualSHA256 = try sha256(fileAt: fileURL)
                    guard actualSHA256 == expectedSHA256 else {
                        throw ModelIntegrityError.hashMismatch(relativePath)
                    }
                }
            }
            try await group.waitForAll()
        }
    }

    static func validate(
        whisperKitModelName: String,
        downloadedFolder: URL,
        fileManager: FileManager = .default,
        expectedFiles customExpectedFiles: [String: String]? = nil,
        expectedFolderName customExpectedFolderName: String? = nil
    ) throws {
        let input = try validationInput(
            whisperKitModelName: whisperKitModelName,
            downloadedFolder: downloadedFolder,
            fileManager: fileManager,
            expectedFiles: customExpectedFiles,
            expectedFolderName: customExpectedFolderName
        )
        for (relativePath, expectedSHA256) in input.manifestFiles.sorted(by: { $0.key < $1.key }) {
            try Task.checkCancellation()
            guard let fileURL = input.actualFiles[relativePath] else {
                throw ModelIntegrityError.missingFile(relativePath)
            }
            let actualSHA256 = try sha256(fileAt: fileURL)
            guard actualSHA256 == expectedSHA256 else {
                throw ModelIntegrityError.hashMismatch(relativePath)
            }
        }
    }

    private struct ValidationInput {
        let manifestFiles: [String: String]
        let actualFiles: [String: URL]
    }

    private static func validationInput(
        whisperKitModelName: String,
        downloadedFolder: URL,
        fileManager: FileManager = .default,
        expectedFiles customExpectedFiles: [String: String]? = nil,
        expectedFolderName customExpectedFolderName: String? = nil
    ) throws -> ValidationInput {
        guard let manifestFiles = customExpectedFiles ?? ModelIntegrityManifest.files[whisperKitModelName] else {
            throw ModelIntegrityError.unsupportedModel(whisperKitModelName)
        }

        let expectedFolderName = customExpectedFolderName ?? "openai_whisper-\(whisperKitModelName)"
        guard downloadedFolder.lastPathComponent == expectedFolderName else {
            throw ModelIntegrityError.unexpectedFolder(
                expected: expectedFolderName,
                actual: downloadedFolder.lastPathComponent
            )
        }

        // macOS の一時ディレクトリでは /var が /private/var へ firmlink されるため、
        // 絶対パス文字列の prefix ではなく enumerator の相対 URL から manifest 上の相対パスを得る。
        guard
            let enumerator = fileManager.enumerator(
                at: downloadedFolder,
                includingPropertiesForKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey],
                options: [.producesRelativePathURLs]
            )
        else {
            throw ModelIntegrityError.missingFile(downloadedFolder.path)
        }

        var actualFiles: [String: URL] = [:]
        var actualDirectories: Set<String> = []
        for case let enumeratedURL as URL in enumerator {
            let fileURL = enumeratedURL.absoluteURL
            let values = try fileURL.resourceValues(forKeys: [.isRegularFileKey, .isDirectoryKey, .isSymbolicLinkKey])
            var relativePath = enumeratedURL.relativePath
            while relativePath.hasPrefix("./") {
                relativePath.removeFirst(2)
            }
            while relativePath.count > 1, relativePath.hasSuffix("/") {
                relativePath.removeLast()
            }
            guard !relativePath.isEmpty,
                !relativePath.hasPrefix("/"),
                !relativePath.split(separator: "/").contains("..")
            else {
                throw ModelIntegrityError.unexpectedFile(enumeratedURL.relativePath)
            }

            if values.isSymbolicLink == true {
                throw ModelIntegrityError.symbolicLink(relativePath)
            }
            if values.isDirectory == true {
                actualDirectories.insert(relativePath)
                continue
            }
            guard values.isRegularFile == true else { continue }
            actualFiles[relativePath] = fileURL
        }

        for relativePath in actualFiles.keys.sorted() where manifestFiles[relativePath] == nil {
            throw ModelIntegrityError.unexpectedFile(relativePath)
        }

        let expectedDirectories = expectedDirectoryPaths(for: Array(manifestFiles.keys))
        for relativePath in actualDirectories.sorted() where !expectedDirectories.contains(relativePath) {
            throw ModelIntegrityError.unexpectedFile(relativePath)
        }

        for relativePath in manifestFiles.keys where actualFiles[relativePath] == nil {
            throw ModelIntegrityError.missingFile(relativePath)
        }
        return ValidationInput(manifestFiles: manifestFiles, actualFiles: actualFiles)
    }

    private static func expectedDirectoryPaths(for filePaths: [String]) -> Set<String> {
        var directories: Set<String> = []
        for filePath in filePaths {
            var components = filePath.split(separator: "/", omittingEmptySubsequences: false).map(String.init)
            components.removeLast()
            var current = ""
            for component in components {
                current = current.isEmpty ? component : "\(current)/\(component)"
                directories.insert(current)
            }
        }
        return directories
    }

    static func sha256(fileAt url: URL) throws -> String {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }

        var hasher = SHA256()
        while true {
            try Task.checkCancellation()
            let chunk = try autoreleasepool(invoking: {
                try handle.read(upToCount: 1024 * 1024)
            })
            guard let chunk, !chunk.isEmpty else { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }
}
