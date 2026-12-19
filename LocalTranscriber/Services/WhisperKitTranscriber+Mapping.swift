import AVFoundation
import Foundation
import WhisperKit

extension WhisperKitTranscriber {
    static let explicitLanguageIDs: Set<String> = [
        "ja", "en", "zh", "ko", "fr", "de", "es", "it", "pt", "ru",
    ]

    func makeDecodingOptions(
        languageID: String,
        vadEnabled: Bool = true,
        concurrentWorkerCount: Int = 4,
        temperatureFallbackCount: Int = 1
    ) -> DecodingOptions {
        if Self.explicitLanguageIDs.contains(languageID) {
            return DecodingOptions(
                language: languageID,
                temperatureFallbackCount: temperatureFallbackCount,
                usePrefillPrompt: true,
                detectLanguage: false,
                skipSpecialTokens: true,
                wordTimestamps: false,
                concurrentWorkerCount: concurrentWorkerCount,
                chunkingStrategy: vadEnabled ? .vad : nil
            )
        }
        return DecodingOptions(
            language: nil,
            temperatureFallbackCount: temperatureFallbackCount,
            usePrefillPrompt: false,
            detectLanguage: true,
            skipSpecialTokens: true,
            wordTimestamps: false,
            concurrentWorkerCount: concurrentWorkerCount,
            chunkingStrategy: vadEnabled ? .vad : nil
        )
    }

    func decodingOptionsByReusingDetectedLanguage(
        _ options: DecodingOptions,
        detectedLanguage: String?
    ) -> DecodingOptions {
        guard let detectedLanguage, !detectedLanguage.isEmpty else { return options }
        var reused = options
        reused.language = detectedLanguage
        reused.usePrefillPrompt = true
        reused.detectLanguage = false
        return reused
    }

    static func containsRecognizedSpeech(_ result: TranscriptionResult) -> Bool {
        result.segments.contains {
            TranscriptTextSanitizer.presentableText(from: $0.text) != nil
        } || TranscriptTextSanitizer.presentableText(from: result.text) != nil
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
