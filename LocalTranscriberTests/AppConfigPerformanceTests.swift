import XCTest

@testable import LocalTranscriber

final class AppConfigPerformanceTests: XCTestCase {
    func testPerformanceSettingsUseDefaultsAndValidateInvalidValues() {
        let fallback = AppConfig(dictionary: [:])
        XCTAssertTrue(fallback.defaultVADEnabled)
        XCTAssertEqual(fallback.transcriptionConcurrentWorkerCount, 4)
        XCTAssertEqual(fallback.transcriptionTemperatureFallbackCount, 1)
        XCTAssertEqual(fallback.progressUpdateThrottleNanoseconds, 100_000_000)
        XCTAssertFalse(fallback.validationErrors.contains("TranscriptionConcurrentWorkerCount is missing or invalid"))

        let invalid = AppConfig(dictionary: [
            "TranscriptionConcurrentWorkerCount": 0,
            "TranscriptionTemperatureFallbackCount": -1,
            "ProgressUpdateThrottleNanoseconds": 0,
            "ComputeMelUnit": "invalid",
        ])
        XCTAssertTrue(invalid.validationErrors.contains("TranscriptionConcurrentWorkerCount is missing or invalid"))
        XCTAssertTrue(invalid.validationErrors.contains("TranscriptionTemperatureFallbackCount is invalid"))
        XCTAssertTrue(invalid.validationErrors.contains("ProgressUpdateThrottleNanoseconds is missing or invalid"))
        XCTAssertTrue(invalid.validationErrors.contains("ComputeMelUnit is missing or invalid"))
    }

    func testPerformanceSettingsAreReadFromDefaultsDictionary() {
        let config = AppConfig(dictionary: [
            "VADEnabledByDefault": false,
            "TranscriptionConcurrentWorkerCount": 6,
            "TranscriptionTemperatureFallbackCount": 2,
            "ProgressUpdateThrottleNanoseconds": 250_000_000,
            "ComputeMelUnit": "cpuOnly",
            "ComputeAudioEncoderUnit": "all",
            "ComputeTextDecoderUnit": "cpuAndGPU",
            "ComputePrefillUnit": "cpuAndNeuralEngine",
        ])

        XCTAssertFalse(config.defaultVADEnabled)
        XCTAssertEqual(config.transcriptionConcurrentWorkerCount, 6)
        XCTAssertEqual(config.transcriptionTemperatureFallbackCount, 2)
        XCTAssertEqual(config.progressUpdateThrottleNanoseconds, 250_000_000)
        XCTAssertEqual(config.computeMelUnitName, "cpuOnly")
        XCTAssertEqual(config.computeAudioEncoderUnitName, "all")
        XCTAssertEqual(config.computeTextDecoderUnitName, "cpuAndGPU")
        XCTAssertEqual(config.computePrefillUnitName, "cpuAndNeuralEngine")
        XCTAssertTrue(config.validationErrors.filter { $0.contains("Compute") || $0.contains("Transcription") }.isEmpty)
    }
}
