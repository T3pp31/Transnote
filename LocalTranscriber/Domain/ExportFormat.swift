import Foundation

enum ExportFormat: String, CaseIterable, Identifiable, Sendable {
    case txt
    case markdown
    case json
    case srt
    case vtt

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .txt: return "TXT"
        case .markdown: return "Markdown"
        case .json: return "JSON"
        case .srt: return "SRT"
        case .vtt: return "VTT"
        }
    }

    var fileExtension: String {
        switch self {
        case .markdown: return "md"
        default: return rawValue
        }
    }
}
