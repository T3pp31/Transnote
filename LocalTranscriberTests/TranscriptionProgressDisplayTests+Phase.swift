import XCTest

@testable import LocalTranscriber

extension TranscriptionProgressDisplayTests {
    func testProgressPhaseRawValuesAreStableIdentifiersMappedToExistingLocalizationKeys() {
        // Given: 識別子（rawValue）と、表示に使う既存のローカライズキーの対応
        let expectations: [(phase: TranscriptionProgressPhase, identifier: String, localizationKey: String)] = [
            (.initializing, "initializing", "準備中…"),
            (.loadingModel, "loadingModel", "モデルを読み込み中…"),
            (.downloadingModel, "downloadingModel", "モデルをダウンロード中…"),
            (.convertingAudio, "convertingAudio", "音声を変換中…"),
            (.transcribing, "transcribing", "文字起こし中…"),
            (.finished, "finished", "完了"),
        ]

        // Then: すべてのフェーズを網羅し、rawValue は表示文言ではなく識別子で、表示名は従来のキーから引かれる
        XCTAssertEqual(expectations.map(\.phase), TranscriptionProgressPhase.allCases)
        for expectation in expectations {
            XCTAssertEqual(expectation.phase.rawValue, expectation.identifier)
            XCTAssertEqual(TranscriptionProgressPhase(rawValue: expectation.identifier), expectation.phase)
            XCTAssertEqual(
                expectation.phase.localizedDisplayName,
                L(expectation.localizationKey, comment: "Transcription progress phase"),
                "phase: \(expectation.identifier)"
            )
        }
    }
}
