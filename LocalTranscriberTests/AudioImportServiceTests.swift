import Darwin
import XCTest

@testable import LocalTranscriber

final class AudioImportServiceTests: XCTestCase {
    var importsRoot: URL!
    var service: AudioImportService!

    override func setUpWithError() throws {
        importsRoot = FileManager.default.temporaryDirectory
            .appendingPathComponent(UUID().uuidString, isDirectory: true)
        service = AudioImportService(importsRoot: importsRoot)
    }

    override func tearDownWithError() throws {
        try? FileManager.default.removeItem(at: importsRoot)
    }

    // MARK: - partial import file cleanup (#140)

    // MARK: - cleanup (#187)

    func makeSourceRoot() throws -> URL {
        let root = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        addTeardownBlock {
            try? FileManager.default.removeItem(at: root)
        }
        return root
    }
}

/// 出力ファイルの作成が途中で失敗し、一時ファイルだけが残る状況を再現する。
final class PartialCreationThenFailFileManager: FileManager, @unchecked Sendable {
    override func createFile(
        atPath path: String,
        contents data: Data?,
        attributes attr: [FileAttributeKey: Any]? = nil
    ) -> Bool {
        _ = super.createFile(atPath: path, contents: Data("partial".utf8), attributes: attr)
        return false
    }
}

final class CopyItemForbiddenFileManager: FileManager, @unchecked Sendable {
    override func copyItem(at srcURL: URL, to dstURL: URL) throws {
        XCTFail("コピー量を制限できない copyItem を呼び出してはならない")
        throw NSError(domain: NSCocoaErrorDomain, code: NSFileWriteUnknownError)
    }
}

final class FIFOAttributesFileManager: FileManager, @unchecked Sendable {
    override func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any] {
        let attributes = try super.attributesOfItem(atPath: path)
        if attributes[.type] as? FileAttributeType != .typeRegular {
            try super.removeItem(atPath: path)
            _ = super.createFile(atPath: path, contents: Data())
        }
        return attributes
    }
}

final class MissingSizeFileManager: FileManager, @unchecked Sendable {
    override func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any] {
        var attributes = try super.attributesOfItem(atPath: path)
        attributes.removeValue(forKey: .size)
        return attributes
    }
}

/// 事前検証に返す属性は元のサイズのまま、実ファイルだけを増加させる。
final class GrowingSourceFileManager: FileManager, @unchecked Sendable {
    private let sourceURL: URL
    private let grownContent: Data
    private var didGrow = false
    private(set) var removedTemporaryFileSizes: [Int64] = []

    init(sourceURL: URL, grownContent: Data) {
        self.sourceURL = sourceURL
        self.grownContent = grownContent
        super.init()
    }

    override func attributesOfItem(atPath path: String) throws -> [FileAttributeKey: Any] {
        let attributes = try super.attributesOfItem(atPath: path)
        if path == sourceURL.path, !didGrow {
            didGrow = true
            try grownContent.write(to: sourceURL)
        }
        return attributes
    }

    override func removeItem(at url: URL) throws {
        if url.lastPathComponent.contains(".tmp-"),
            let size = try super.attributesOfItem(atPath: url.path)[.size] as? NSNumber
        {
            removedTemporaryFileSizes.append(size.int64Value)
        }
        try super.removeItem(at: url)
    }
}

/// 要求長より少ないバイト数だけ書き込むストリームを生成し、write 呼び出しを記録する。
final class PartialWriteOutputStreamRecorder: @unchecked Sendable {
    struct WriteCall {
        let requested: Int
        let written: Int
    }

    private let maxBytesPerWrite: Int
    private let lock = NSLock()
    private var calls: [WriteCall] = []

    init(maxBytesPerWrite: Int) {
        self.maxBytesPerWrite = maxBytesPerWrite
    }

    var writeCalls: [WriteCall] {
        lock.lock()
        defer { lock.unlock() }
        return calls
    }

    func makeStream(url: URL) -> (any AudioImportOutputStream)? {
        guard let base = OutputStream(url: url, append: false) else {
            return nil
        }
        return PartialWriteOutputStream(base: base, maxBytesPerWrite: maxBytesPerWrite) { [weak self] call in
            guard let self else { return }
            self.lock.lock()
            self.calls.append(call)
            self.lock.unlock()
        }
    }
}

final class PartialWriteOutputStream: AudioImportOutputStream {
    private let base: OutputStream
    private let maxBytesPerWrite: Int
    private let record: (PartialWriteOutputStreamRecorder.WriteCall) -> Void

    init(
        base: OutputStream,
        maxBytesPerWrite: Int,
        record: @escaping (PartialWriteOutputStreamRecorder.WriteCall) -> Void
    ) {
        self.base = base
        self.maxBytesPerWrite = maxBytesPerWrite
        self.record = record
    }

    func open() {
        base.open()
    }

    func close() {
        base.close()
    }

    func write(_ buffer: UnsafePointer<UInt8>, maxLength len: Int) -> Int {
        let limitedLength = min(len, maxBytesPerWrite)
        let written = limitedLength > 0 ? base.write(buffer, maxLength: limitedLength) : 0
        record(PartialWriteOutputStreamRecorder.WriteCall(requested: len, written: written))
        return written
    }
}
