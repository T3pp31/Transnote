import Foundation

struct TranscriptionProgressDisplay: Equatable {
    enum ProgressStyle: Equatable {
        case hidden
        case indeterminate
        case determinate
    }

    let phase: TranscriptionProgressPhase
    let style: ProgressStyle
    let fraction: Double?
    let primaryLabel: String
    let detailLabel: String?
    let presentablePartialText: String?
    /// アクセシビリティラベルにモデル名として連結できる値。詳細表示の先頭要素とは独立させる。
    let modelDisplayName: String?

    var accessibilityLabel: String {
        if let modelDisplayName, !modelDisplayName.isEmpty {
            return String(
                format: NSLocalizedString("%@、%@", comment: "Progress label and model name"),
                primaryLabel,
                modelDisplayName
            )
        }
        return primaryLabel
    }

    var accessibilityValue: String {
        switch style {
        case .determinate:
            let percent = Int((fraction ?? 0) * 100)
            return String(
                format: NSLocalizedString("%dパーセント完了", comment: "Accessible progress percentage"),
                percent
            )
        case .indeterminate:
            return NSLocalizedString("進行中", comment: "Accessible indeterminate progress value")
        case .hidden:
            return ""
        }
    }

    static func from(update: TranscriptionProgressUpdate) -> TranscriptionProgressDisplay {
        let primaryLabel = update.phase.localizedDisplayName
        let clampedFraction = min(1.0, max(0.0, update.fraction.isFinite ? update.fraction : 0))
        // 表示可否の判定と本文更新で、同じ累積テキストを再サニタイズしない。
        // TranscriptPartialTextBuilder 等で事前サニタイズ済みの場合は正規表現走査自体を省略する。
        let presentablePartialText: String?
        if let partialText = update.partialText {
            if update.isPartialTextSanitized {
                presentablePartialText = partialText.isEmpty ? nil : partialText
            } else {
                presentablePartialText = TranscriptTextSanitizer.presentableText(from: partialText)
            }
        } else {
            presentablePartialText = nil
        }
        let detailLabel = makeDetailLabel(
            for: update,
            fraction: clampedFraction,
            hasPresentablePartialText: presentablePartialText != nil
        )

        let style: ProgressStyle
        let fraction: Double?

        switch update.phase {
        case .downloadingModel:
            style = .determinate
            fraction = clampedFraction
        case .transcribing:
            if update.fraction > 0 {
                style = .determinate
                fraction = clampedFraction
            } else {
                // 実進捗が不明な場合は indeterminate 表示
                style = .indeterminate
                fraction = nil
            }
        case .loadingModel, .convertingAudio, .initializing:
            style = .indeterminate
            fraction = nil
        case .finished:
            style = .hidden
            fraction = 1.0
        }

        return TranscriptionProgressDisplay(
            phase: update.phase,
            style: style,
            fraction: fraction,
            primaryLabel: primaryLabel,
            detailLabel: detailLabel,
            presentablePartialText: presentablePartialText,
            modelDisplayName: update.modelDisplayName
        )
    }

    static func idle() -> TranscriptionProgressDisplay {
        TranscriptionProgressDisplay(
            phase: .finished,
            style: .hidden,
            fraction: nil,
            primaryLabel: NSLocalizedString("待機中", comment: "Idle state label"),
            detailLabel: nil,
            presentablePartialText: nil,
            modelDisplayName: nil
        )
    }

    static func done() -> TranscriptionProgressDisplay {
        TranscriptionProgressDisplay(
            phase: .finished,
            style: .hidden,
            fraction: 1.0,
            primaryLabel: NSLocalizedString("完了", comment: "Done state label"),
            detailLabel: nil,
            presentablePartialText: nil,
            modelDisplayName: nil
        )
    }

    private static let byteCountFormatter: ByteCountFormatter = {
        let formatter = ByteCountFormatter()
        formatter.countStyle = .file
        return formatter
    }()

    // 同じ設定を再利用し、MainActor 外からの同期呼び出しでも同時に使用しない。
    private static let byteCountFormatterLock = NSLock()

    private static func makeDetailLabel(
        for update: TranscriptionProgressUpdate,
        fraction: Double,
        hasPresentablePartialText: Bool
    ) -> String? {
        switch update.phase {
        case .downloadingModel:
            var detail = ""
            if let modelName = update.modelDisplayName {
                detail = modelName
            }
            if let resume = update.resumeState {
                detail = detail.isEmpty ? resume : "\(detail) · \(resume)"
            }
            if let completed = update.completedUnitCount,
                let total = update.totalUnitCount,
                total > 0
            {
                byteCountFormatterLock.lock()
                defer { byteCountFormatterLock.unlock() }
                let completedText = byteCountFormatter.string(fromByteCount: completed)
                let totalText = byteCountFormatter.string(fromByteCount: total)
                return detail.isEmpty
                    ? "\(completedText) / \(totalText)"
                    : "\(detail) · \(completedText) / \(totalText)"
            }
            let percent = Int(fraction * 100)
            return detail.isEmpty ? "\(percent)%" : "\(detail) · \(percent)%"

        case .loadingModel:
            let guidance = NSLocalizedString(
                "初回のモデル読み込みは時間がかかることがあります",
                comment: "Loading model indeterminate progress guidance"
            )
            if let modelName = update.modelDisplayName, !modelName.isEmpty {
                return "\(modelName) · \(guidance)"
            }
            return guidance

        case .transcribing:
            let percent = Int(fraction * 100)
            if hasPresentablePartialText {
                let partialGuidance = NSLocalizedString("途中結果を表示中", comment: "Partial transcription guidance")
                return percent > 0 ? "\(partialGuidance) · \(percent)%" : partialGuidance
            }
            return percent > 0 ? "\(percent)%" : nil

        case .convertingAudio:
            // 実際の処理は WhisperKit が音声ファイルを読み込み、モデルの前処理（MelSpectrogram 等）を
            // 行う段階。画面上ではその内容が分かる文言にする。
            if let modelName = update.modelDisplayName, !modelName.isEmpty {
                return "\(modelName) · "
                    + NSLocalizedString(
                        "音声を読み込んでいます（モデルの前処理）",
                        comment: "Converting audio progress guidance"
                    )
            }
            return NSLocalizedString(
                "音声を読み込んでいます（モデルの前処理）",
                comment: "Converting audio progress guidance"
            )

        case .initializing:
            return NSLocalizedString(
                "文字起こしの準備をしています。",
                comment: "Initializing indeterminate progress guidance"
            )

        case .finished:
            return update.modelDisplayName
        }
    }
}
