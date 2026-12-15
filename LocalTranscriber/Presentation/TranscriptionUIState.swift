import Foundation

/// メイン画面のステータスバーと結果エリアの表示に使う文字起こしの UI 状態（Presentation 専用）。
enum TranscriptionUIState: Equatable, Sendable {
    case idle
    case preparing
    case transcribing
    case done
    case error(String)
}
