import Foundation

/// 文字起こし・モデル準備の進行フェーズ。
/// rawValue は表示文言から独立した安定識別子（ケース名）とする。
/// 表示名（Localizable.xcstrings のキー）との対応は Presentation の `DomainLocalization.swift` で明示する。
enum TranscriptionProgressPhase: String, CaseIterable, Sendable {
    case initializing
    case loadingModel
    case downloadingModel
    case convertingAudio
    case transcribing
    case finished
}
