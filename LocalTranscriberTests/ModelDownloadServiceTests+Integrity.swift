import XCTest

@testable import LocalTranscriber

extension ModelDownloadServiceTests {
    func testModelIntegrityValidatorAcceptsExactManifestContents() throws {
        let folder = temporaryRoot.appendingPathComponent("openai_whisper-test", isDirectory: true)
        let nested = folder.appendingPathComponent("TextDecoder.mlmodelc/weights", isDirectory: true)
        try FileManager.default.createDirectory(at: nested, withIntermediateDirectories: true)
        try Data("model".utf8).write(to: nested.appendingPathComponent("weight.bin"))

        XCTAssertNoThrow(
            try ModelIntegrityValidator.validate(
                whisperKitModelName: "test",
                downloadedFolder: folder,
                expectedFiles: [
                    "TextDecoder.mlmodelc/weights/weight.bin":
                        "9372c470eeadd5ecd9c3c74c2b3cb633f8e2f2fad799250a0f70d652b6b825e4"
                ]
            )
        )
    }

    func testModelIntegrityValidatorRejectsMismatchMissingAndUnexpectedFiles() throws {
        let folder = temporaryRoot.appendingPathComponent("openai_whisper-test", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("model".utf8).write(to: folder.appendingPathComponent("config.json"))
        let expectedFiles = [
            "config.json": "9372c470eeadd5ecd9c3c74c2b3cb633f8e2f2fad799250a0f70d652b6b825e4",
            "generation_config.json": "e3b0c44298fc1c149afbf4c8996fb92427ae41e4649b934ca495991b7852b855",
        ]

        XCTAssertThrowsError(
            try ModelIntegrityValidator.validate(
                whisperKitModelName: "test",
                downloadedFolder: folder,
                expectedFiles: expectedFiles
            )
        ) { error in
            XCTAssertEqual(error as? ModelIntegrityError, .missingFile("generation_config.json"))
        }

        try Data().write(to: folder.appendingPathComponent("generation_config.json"))
        try Data("extra".utf8).write(to: folder.appendingPathComponent("unexpected.bin"))
        XCTAssertThrowsError(
            try ModelIntegrityValidator.validate(
                whisperKitModelName: "test",
                downloadedFolder: folder,
                expectedFiles: expectedFiles
            )
        ) { error in
            XCTAssertEqual(error as? ModelIntegrityError, .unexpectedFile("unexpected.bin"))
        }

        try FileManager.default.removeItem(at: folder.appendingPathComponent("unexpected.bin"))
        try Data("tampered".utf8).write(to: folder.appendingPathComponent("config.json"))
        XCTAssertThrowsError(
            try ModelIntegrityValidator.validate(
                whisperKitModelName: "test",
                downloadedFolder: folder,
                expectedFiles: expectedFiles
            )
        ) { error in
            XCTAssertEqual(error as? ModelIntegrityError, .hashMismatch("config.json"))
        }
    }

    func testModelIntegrityValidatorRejectsUnexpectedEmptyDirectory() throws {
        let folder = temporaryRoot.appendingPathComponent("openai_whisper-test", isDirectory: true)
        let unexpectedDirectory = folder.appendingPathComponent("evil", isDirectory: true)
        try FileManager.default.createDirectory(at: unexpectedDirectory, withIntermediateDirectories: true)
        try Data("model".utf8).write(to: folder.appendingPathComponent("config.json"))

        XCTAssertThrowsError(
            try ModelIntegrityValidator.validate(
                whisperKitModelName: "test",
                downloadedFolder: folder,
                expectedFiles: [
                    "config.json": "9372c470eeadd5ecd9c3c74c2b3cb633f8e2f2fad799250a0f70d652b6b825e4"
                ]
            )
        ) { error in
            XCTAssertEqual(error as? ModelIntegrityError, .unexpectedFile("evil"))
        }
    }

    func testModelIntegrityValidatorHandlesSymlinkedParentDirectories() throws {
        let realParent = temporaryRoot.appendingPathComponent("real-parent", isDirectory: true)
        let linkedParent = temporaryRoot.appendingPathComponent("linked-parent", isDirectory: true)
        try FileManager.default.createDirectory(at: realParent, withIntermediateDirectories: true)
        try FileManager.default.createSymbolicLink(at: linkedParent, withDestinationURL: realParent)

        let folder = linkedParent.appendingPathComponent("openai_whisper-test", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try Data("model".utf8).write(to: folder.appendingPathComponent("config.json"))

        XCTAssertNoThrow(
            try ModelIntegrityValidator.validate(
                whisperKitModelName: "test",
                downloadedFolder: folder,
                expectedFiles: [
                    "config.json": "9372c470eeadd5ecd9c3c74c2b3cb633f8e2f2fad799250a0f70d652b6b825e4"
                ]
            )
        )
    }

    func testModelIntegrityValidatorRejectsUnsupportedModelAndSymlink() throws {
        let folder = temporaryRoot.appendingPathComponent("openai_whisper-test", isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)

        XCTAssertThrowsError(
            try ModelIntegrityValidator.validate(
                whisperKitModelName: "unknown",
                downloadedFolder: folder,
                expectedFiles: nil,
                expectedFolderName: "openai_whisper-test"
            )
        ) { error in
            XCTAssertEqual(error as? ModelIntegrityError, .unsupportedModel("unknown"))
        }

        let target = temporaryRoot.appendingPathComponent("outside-target.bin")
        try FileManager.default.createSymbolicLink(
            at: folder.appendingPathComponent("config.json"), withDestinationURL: target)
        XCTAssertThrowsError(
            try ModelIntegrityValidator.validate(
                whisperKitModelName: "test",
                downloadedFolder: folder,
                expectedFiles: [
                    "config.json": "9372c470eeadd5ecd9c3c74c2b3cb633f8e2f2fad799250a0f70d652b6b825e4"
                ]
            )
        ) { error in
            XCTAssertEqual(error as? ModelIntegrityError, .symbolicLink("config.json"))
        }
    }

    func testModelIntegritySHA256StreamsFileContents() throws {
        let file = temporaryRoot.appendingPathComponent("model.bin")
        try Data("model".utf8).write(to: file)
        XCTAssertEqual(
            try ModelIntegrityValidator.sha256(fileAt: file),
            "9372c470eeadd5ecd9c3c74c2b3cb633f8e2f2fad799250a0f70d652b6b825e4"
        )

        let oneMiBFile = temporaryRoot.appendingPathComponent("one-mib.bin")
        try Data(repeating: 0xAB, count: 1024 * 1024).write(to: oneMiBFile)
        XCTAssertEqual(
            try ModelIntegrityValidator.sha256(fileAt: oneMiBFile),
            "074c29674e21baa420ee0eca0d85b9283b0cfb3ac912da2098f6b3a7f8d6678f"
        )

        let multiChunkFile = temporaryRoot.appendingPathComponent("multi-chunk.bin")
        try Data(repeating: 0xAB, count: 2 * 1024 * 1024 + 123).write(to: multiChunkFile)
        XCTAssertEqual(
            try ModelIntegrityValidator.sha256(fileAt: multiChunkFile),
            "37b1d13ae23672295cf514effe7cf39442109978a5dbfa544226827137584d4f"
        )
    }
}
