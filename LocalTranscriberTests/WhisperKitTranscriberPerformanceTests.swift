import CoreML
import WhisperKit
import XCTest

@testable import LocalTranscriber

final class WhisperKitTranscriberPerformanceTests: XCTestCase {
    func testDecodingOptionsUseConfiguredPerformanceValues() async {
        let transcriber = WhisperKitTranscriber()

        let explicit = await transcriber.makeDecodingOptions(
            languageID: "ja",
            vadEnabled: true,
            concurrentWorkerCount: 4,
            temperatureFallbackCount: 1
        )

        XCTAssertEqual(explicit.language, "ja")
        XCTAssertEqual(explicit.temperatureFallbackCount, 1)
        XCTAssertFalse(explicit.detectLanguage)
        XCTAssertTrue(explicit.usePrefillPrompt)
        XCTAssertFalse(explicit.wordTimestamps)
        XCTAssertEqual(explicit.concurrentWorkerCount, 4)
        XCTAssertEqual(explicit.chunkingStrategy, .vad)
    }

    func testDetectedLanguageIsReusedForLaterChunks() async {
        let transcriber = WhisperKitTranscriber()
        let automatic = await transcriber.makeDecodingOptions(
            languageID: "auto",
            vadEnabled: true,
            concurrentWorkerCount: 4,
            temperatureFallbackCount: 1
        )
        XCTAssertNil(automatic.language)
        XCTAssertTrue(automatic.detectLanguage)
        XCTAssertFalse(automatic.usePrefillPrompt)

        let reused = await transcriber.decodingOptionsByReusingDetectedLanguage(
            automatic,
            detectedLanguage: "ja"
        )

        XCTAssertEqual(reused.language, "ja")
        XCTAssertFalse(reused.detectLanguage)
        XCTAssertTrue(reused.usePrefillPrompt)
        XCTAssertEqual(reused.temperatureFallbackCount, automatic.temperatureFallbackCount)
        XCTAssertEqual(reused.concurrentWorkerCount, automatic.concurrentWorkerCount)
        XCTAssertEqual(reused.chunkingStrategy, automatic.chunkingStrategy)
    }

    func testModelComputeOptionsAreMappedFromConfigurationNames() {
        let options = WhisperKitTranscriber.modelComputeOptions(
            mel: "cpuAndGPU",
            audioEncoder: "cpuAndNeuralEngine",
            textDecoder: "cpuAndNeuralEngine",
            prefill: "cpuOnly"
        )

        XCTAssertEqual(options.melCompute, .cpuAndGPU)
        XCTAssertEqual(options.audioEncoderCompute, .cpuAndNeuralEngine)
        XCTAssertEqual(options.textDecoderCompute, .cpuAndNeuralEngine)
        XCTAssertEqual(options.prefillCompute, .cpuOnly)
    }
}
