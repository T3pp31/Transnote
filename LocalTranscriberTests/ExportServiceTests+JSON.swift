import XCTest

@testable import LocalTranscriber

extension ExportServiceTests {
    func testJSONExportIsValidAndRoundTrips() throws {
        // computed property のため、比較対象は同じインスタンスを保持する。
        let transcript = sampleTranscript
        let content = try exportService.content(for: transcript, format: .json)
        let data = content.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(Transcript.self, from: data)
        XCTAssertEqual(decoded.id, transcript.id)
        XCTAssertEqual(decoded.sourceFileName, transcript.sourceFileName)
        XCTAssertEqual(decoded.language, transcript.language)
        XCTAssertEqual(
            decoded.createdAt.timeIntervalSince1970,
            transcript.createdAt.timeIntervalSince1970,
            accuracy: 1.0,
            "ISO8601 の秒未満切り捨てを許容しつつ createdAt を保持すること"
        )
        XCTAssertEqual(decoded.fullText, transcript.fullText)
        XCTAssertEqual(decoded.segments.count, transcript.segments.count)
        for (decodedSegment, expected) in zip(decoded.segments, transcript.segments) {
            XCTAssertEqual(decodedSegment.id, expected.id)
            XCTAssertEqual(decodedSegment.startTime, expected.startTime)
            XCTAssertEqual(decodedSegment.endTime, expected.endTime)
            XCTAssertEqual(decodedSegment.text, expected.text)
        }
    }

    func testJSONExportIncludesSchemaVersion() throws {
        let content = try exportService.content(for: sampleTranscript, format: .json)
        let data = try XCTUnwrap(content.data(using: .utf8))
        let json = try XCTUnwrap(
            JSONSerialization.jsonObject(with: data) as? [String: Any]
        )
        XCTAssertEqual(json["schemaVersion"] as? Int, Transcript.currentSchemaVersion)
    }

    func testJSONDecodeWithoutSchemaVersionUsesDefault() throws {
        let json = """
            {
              "id": "\(UUID().uuidString)",
              "sourceFileName": "test.wav",
              "language": "ja",
              "createdAt": "2026-01-01T00:00:00Z",
              "fullText": "hello",
              "segments": []
            }
            """
        let data = json.data(using: .utf8)!
        let decoder = JSONDecoder()
        decoder.dateDecodingStrategy = .iso8601
        let decoded = try decoder.decode(Transcript.self, from: data)
        XCTAssertEqual(decoded.schemaVersion, Transcript.currentSchemaVersion)
    }
}
