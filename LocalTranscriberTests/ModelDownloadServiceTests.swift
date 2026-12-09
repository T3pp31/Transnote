import XCTest

@testable import LocalTranscriber

final class ModelDownloadServiceTests: XCTestCase {
    var temporaryRoot: URL!
    var service: ModelDownloadService!
    var availability: ModelAvailabilityService!

    override func setUpWithError() throws {
        temporaryRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: temporaryRoot, withIntermediateDirectories: true)
        availability = ModelAvailabilityService(modelsRoot: temporaryRoot)
        service = ModelDownloadService(
            modelsRoot: temporaryRoot,
            modelAvailability: availability,
            verifyModelIntegrity: { _, _ in },
            sleepClock: ContinuousSleepClock()
        )
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: temporaryRoot)
        temporaryRoot = nil
        service = nil
        availability = nil
    }

    func makeModelFolder(_ name: String) throws -> URL {
        let folder = temporaryRoot.appendingPathComponent(name, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        for modelName in ["MelSpectrogram", "AudioEncoder", "TextDecoder"] {
            try Data("model".utf8).write(to: folder.appendingPathComponent("\(modelName).mlmodelc"))
        }
        return folder
    }
}

final class AttemptCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var count = 0

    @discardableResult
    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        count += 1
        return count
    }

    var value: Int {
        lock.lock()
        defer { lock.unlock() }
        return count
    }
}

final class LockedFlag: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false

    func set(_ newValue: Bool) {
        lock.lock()
        defer { lock.unlock() }
        flag = newValue
    }

    var value: Bool {
        lock.lock()
        defer { lock.unlock() }
        return flag
    }
}

final class IntegrityVerifierCallRecorder: @unchecked Sendable {
    private let lock = NSLock()
    private var recordedCalls: [(variant: String, path: String)] = []

    @discardableResult
    func record(variant: String, path: URL) -> Int {
        lock.lock()
        defer { lock.unlock() }
        recordedCalls.append((variant: variant, path: Self.normalizedPath(path.path)))
        return recordedCalls.count
    }

    static func normalizedPath(_ path: String) -> String {
        var normalized = path
        while normalized.count > 1, normalized.hasSuffix("/") {
            normalized.removeLast()
        }
        return normalized
    }

    var count: Int {
        lock.lock()
        defer { lock.unlock() }
        return recordedCalls.count
    }

    var variants: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recordedCalls.map { $0.variant }
    }

    var paths: [String] {
        lock.lock()
        defer { lock.unlock() }
        return recordedCalls.map { $0.path }
    }
}

final class ModelDeletionFailingFileManager: FileManager, @unchecked Sendable {
    override func removeItem(at URL: URL) throws {
        throw NSError(
            domain: NSCocoaErrorDomain,
            code: NSFileWriteNoPermissionError,
            userInfo: [NSFilePathErrorKey: URL.path]
        )
    }
}
