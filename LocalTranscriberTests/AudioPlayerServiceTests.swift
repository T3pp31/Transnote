import Combine
import XCTest

@testable import LocalTranscriber

@MainActor
final class AudioPlayerServiceTests: XCTestCase {
    var service: AudioPlayerService!
    var tempAudioURL: URL!

    override func setUp() async throws {
        service = AudioPlayerService()
        tempAudioURL = try Self.makeSilentWAV(duration: 3.0)
    }

    override func tearDown() async throws {
        service.stop()
        service = nil
        if let tempAudioURL {
            try? FileManager.default.removeItem(at: tempAudioURL)
        }
        tempAudioURL = nil
    }

    func waitUntil(timeout: TimeInterval, condition: @escaping () -> Bool) async -> Bool {
        let deadline = Date().addingTimeInterval(timeout)
        while Date() < deadline {
            if condition() {
                return true
            }
            try? await Task.sleep(nanoseconds: 50_000_000)
        }
        return condition()
    }

    static func makeSilentWAV(duration: TimeInterval) throws -> URL {
        let sampleRate = 44_100
        let channelCount = 1
        let bitsPerSample = 16
        let frameCount = Int(duration * Double(sampleRate))
        let bytesPerFrame = channelCount * bitsPerSample / 8
        let dataSize = frameCount * bytesPerFrame

        var data = Data()
        data.append(contentsOf: [0x52, 0x49, 0x46, 0x46])
        data.append(UInt32(36 + dataSize).littleEndianData)
        data.append(contentsOf: [0x57, 0x41, 0x56, 0x45])
        data.append(contentsOf: [0x66, 0x6D, 0x74, 0x20])
        data.append(UInt32(16).littleEndianData)
        data.append(UInt16(1).littleEndianData)
        data.append(UInt16(channelCount).littleEndianData)
        data.append(UInt32(sampleRate).littleEndianData)
        let byteRate = sampleRate * channelCount * bitsPerSample / 8
        data.append(UInt32(byteRate).littleEndianData)
        let blockAlign = channelCount * bitsPerSample / 8
        data.append(UInt16(blockAlign).littleEndianData)
        data.append(UInt16(bitsPerSample).littleEndianData)
        data.append(contentsOf: [0x64, 0x61, 0x74, 0x61])
        data.append(UInt32(dataSize).littleEndianData)
        data.append(Data(count: dataSize))

        let url = FileManager.default.temporaryDirectory
            .appendingPathComponent("audio-player-test-\(UUID().uuidString).wav")
        try data.write(to: url)
        return url
    }
}

extension UInt16 {
    fileprivate var littleEndianData: Data {
        withUnsafeBytes(of: littleEndian) { Data($0) }
    }
}

extension UInt32 {
    fileprivate var littleEndianData: Data {
        withUnsafeBytes(of: littleEndian) { Data($0) }
    }
}
