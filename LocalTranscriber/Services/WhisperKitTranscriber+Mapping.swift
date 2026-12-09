import AVFoundation
import Foundation
import WhisperKit

extension WhisperKitTranscriber {
    static let explicitLanguageIDs: Set<String> = [
        "ja", "en", "zh", "ko", "fr", "de", "es", "it", "pt", "ru",
    ]

    /// 長時間音声を指定チャンク長で分割して一時ファイルを返す。
    /// 分割不要（既にチャンク長以下）の場合は元ファイルを返す。

    func makeDecodingOptions(languageID: String, vadEnabled: Bool = false) -> DecodingOptions {

        if Self.explicitLanguageIDs.contains(languageID) {

            return DecodingOptions(
                language: languageID,
                usePrefillPrompt: true,
                detectLanguage: false,
                skipSpecialTokens: true,
                chunkingStrategy: vadEnabled ? .vad : nil
            )
        }
        return DecodingOptions(
            language: nil,
            usePrefillPrompt: false,
            detectLanguage: true,
            skipSpecialTokens: true,
            chunkingStrategy: vadEnabled ? .vad : nil
        )
    }

    static func decodeWordTokens(_ tokens: [Int], using tokenizer: WhisperTokenizer) -> String {
        let wordTokens = tokens.filter { $0 < tokenizer.specialTokens.specialTokenBegin }
        guard !wordTokens.isEmpty else { return "" }
        return TranscriptTextSanitizer.sanitize(tokenizer.decode(tokens: wordTokens))
    }

    static func mapWhisperKitSegment(
        _ segment: TranscriptionSegment,
        tokenizer: WhisperTokenizer
    ) -> TranscriptSegment {
        let text =
            TranscriptTextSanitizer.presentableText(from: segment.text)
            ?? decodeWordTokens(segment.tokens, using: tokenizer)
        return TranscriptSegment(
            startTime: TimeInterval(segment.start),
            endTime: TimeInterval(segment.end),
            text: text
        )
    }

    static func mapWhisperKitSegment(_ segment: TranscriptionSegment) -> TranscriptSegment {
        TranscriptSegment(
            startTime: TimeInterval(segment.start),
            endTime: TimeInterval(segment.end),
            text: TranscriptTextSanitizer.presentableText(from: segment.text) ?? ""
        )
    }

    func mapToTranscript(
        _ result: TranscriptionResult,
        sourceFileName: String,
        tokenizer: WhisperTokenizer?,
        modelID: String?,
        sourceFileFingerprint: String?
    ) -> Transcript {
        let segments: [TranscriptSegment]
        if let tokenizer {
            segments = result.segments.map { Self.mapWhisperKitSegment($0, tokenizer: tokenizer) }
        } else {
            segments = result.segments.map(Self.mapWhisperKitSegment)
        }

        let fullText =
            TranscriptTextSanitizer.presentableText(from: result.text)
            ?? TranscriptTextSanitizer.sanitize(result.text)

        return Transcript(
            sourceFileName: sourceFileName,
            language: result.language.isEmpty ? nil : result.language,
            fullText: fullText,
            segments: segments,
            modelID: modelID,
            sourceFileFingerprint: sourceFileFingerprint
        )
    }

}
