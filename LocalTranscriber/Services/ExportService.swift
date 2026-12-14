import Foundation

struct ExportService {
    func content(for transcript: Transcript, format: ExportFormat) throws -> String {
        try validateSegments(transcript.segments)
        switch format {
        case .txt:
            return exportTXT(transcript)
        case .markdown:
            return exportMarkdown(transcript)
        case .json:
            return try exportJSON(transcript)
        case .srt:
            return exportSRT(transcript)
        case .vtt:
            return exportVTT(transcript)
        }
    }

    func write(transcript: Transcript, format: ExportFormat, to url: URL) throws {
        let text = try content(for: transcript, format: format)
        do {
            try text.write(to: url, atomically: true, encoding: .utf8)
        } catch {
            throw AppError.exportFailedWithReason(error)
        }
    }

    /// 字幕 segment の開始・終了順、重なり、範囲を検証する。
    /// - 負の値・NaN・start > end は不正
    /// - 前の segment の end が次の start より大きい（重なり）は不正
    /// 不正があった場合、エクスポートを中断してユーザーへ通知する。
    private func validateSegments(_ segments: [TranscriptSegment]) throws {
        var previousEnd: TimeInterval?
        for segment in segments {
            guard segment.startTime.isFinite,
                segment.endTime.isFinite,
                segment.startTime >= 0,
                segment.endTime >= 0
            else {
                throw AppError.exportFailed("字幕の時間情報が不正です（負の値または非数値）。")
            }
            guard segment.endTime > segment.startTime else {
                throw AppError.exportFailed("字幕の開始時刻が終了時刻より後になっています。")
            }
            let maximumSeconds = Double(Int.max / 1_000_000)
            guard segment.startTime <= maximumSeconds,
                segment.endTime <= maximumSeconds
            else {
                throw AppError.exportFailed("字幕の時間情報が不正です（範囲外の値）。")
            }
            if let previousEnd, segment.startTime < previousEnd {
                throw AppError.exportFailed("字幕セグメントが重なっています。")
            }
            previousEnd = segment.endTime
        }
    }

    private func exportTXT(_ transcript: Transcript) -> String {
        transcript.fullText
    }

    private func exportMarkdown(_ transcript: Transcript) -> String {
        var lines: [String] = []
        lines.reserveCapacity(transcript.segments.count + 9)
        lines.append("# Transcript: \(escapeMarkdownSingleLine(transcript.sourceFileName))")
        lines.append("")
        if let language = transcript.language {
            lines.append("Language: \(escapeMarkdownSingleLine(language))")
            lines.append("")
        }
        lines.append("## Full Text")
        lines.append("")
        // 全文の Markdown 書式は維持し、生 HTML のみテキストとして扱う。
        lines.append(escapeMarkdownHTML(transcript.fullText))
        lines.append("")
        lines.append("## Segments")
        lines.append("")

        // 本文の無いセグメント（全文を消去した後など）は、本文と食い違う空行として出さない。
        for segment in transcript.segments where segmentHasVisibleText(segment.text) {
            let start = formatTimestamp(segment.startTime, separator: UInt8(ascii: "."))
            let end = formatTimestamp(segment.endTime, separator: UInt8(ascii: "."))
            // 続き行が別のリスト・引用・コードブロックを開始しないよう、本文を 1 行に収める。
            lines.append("- [\(start) --> \(end)] \(escapeMarkdownSingleLine(segment.text))")
        }

        return lines.joined(separator: "\n")
    }

    /// 出力形式ごとに差が出ないよう、「本文が無い」判定は改行系の空白も含めて一元化する。
    private func segmentHasVisibleText(_ text: String) -> Bool {
        text.unicodeScalars.contains { !CharacterSet.whitespacesAndNewlines.contains($0) }
    }

    /// Markdown の見出し・リスト・リンク・打ち消し線・表を壊さないよう、
    /// 改行を空白に置換しつつ特殊文字と生 HTML を 1 パスでエスケープする。
    private func escapeMarkdownSingleLine(_ text: String) -> String {
        let utf8 = text.utf8
        var needsTransform = false
        for byte in utf8 {
            switch byte {
            case 0x0A, 0x0D,  // \n, \r
                0x5C, 0x2A, 0x5F, 0x5B, 0x5D, 0x23, 0x60, 0x7E, 0x7C:  // \ * _ [ ] # ` ~ |
                needsTransform = true
            default:
                if htmlEntity(for: byte) != nil {
                    needsTransform = true
                }
            }
            if needsTransform { break }
        }
        guard needsTransform else { return text }

        var output: [UInt8] = []
        output.reserveCapacity(utf8.count + 16)
        var iterator = utf8.makeIterator()
        var pendingByte: UInt8?

        while true {
            let byte: UInt8
            if let next = pendingByte {
                byte = next
                pendingByte = nil
            } else if let next = iterator.next() {
                byte = next
            } else {
                break
            }

            switch byte {
            case 0x0D:  // \r or \r\n -> " "
                if let next = iterator.next(), next != 0x0A {
                    pendingByte = next
                }
                output.append(0x20)
            case 0x0A:  // \n -> " "
                output.append(0x20)
            case 0x5C, 0x2A, 0x5F, 0x5B, 0x5D, 0x23, 0x60, 0x7E, 0x7C:
                output.append(0x5C)  // '\'
                output.append(byte)
            default:
                if !appendHTMLEscapedByte(byte, to: &output) {
                    output.append(byte)
                }
            }
        }

        return String(decoding: output, as: UTF8.self)
    }

    /// コード内では HTML 実体参照も文字どおり表示されるため、元のソースを保持する。
    private func escapeMarkdownHTML(_ text: String) -> String {
        guard containsHTMLSpecialByte(text) else { return text }

        // Foundation はコード内の改行を LF として位置を報告する。解析用だけ正規化し、
        // 出力には元の改行とコードを使用する。
        let source = text.replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        guard
            let parsed = try? AttributedString(
                markdown: source, options: .init(appliesSourcePositionAttributes: true)
            )
        else { return escapeHTML(text) }

        var removedCarriageReturns = IndexSet()
        var offset = 0
        var previousWasCR = false
        for byte in text.utf8 {
            if byte == 10 && previousWasCR {
                removedCarriageReturns.insert(offset - 1)
            } else {
                offset += 1
            }
            previousWasCR = byte == 13
        }
        func originalIndex(_ index: String.Index) -> String.Index {
            let offset = source.utf8.distance(from: source.startIndex, to: index)
            let originalOffset = offset + removedCarriageReturns.count(in: 0..<offset)
            return text.utf8.index(text.startIndex, offsetBy: originalOffset)
        }

        let lines = source.split(separator: "\n", omittingEmptySubsequences: false)
        let codeRanges = parsed.runs.compactMap { run -> Range<String.Index>? in
            let isCodeBlock =
                run.presentationIntent?.components.contains {
                    if case .codeBlock = $0.kind { return true }
                    return false
                } == true
            guard isCodeBlock || run.inlinePresentationIntent?.contains(.code) == true,
                let position = run.markdownSourcePosition
            else { return nil }
            guard let range = markdownSourceRange(position, in: source, lines: lines) else { return nil }
            // 引用・リスト内のフェンスでは、開始行のコンテナ記号も保持する。
            let start = isCodeBlock ? lines[position.startLine - 1].startIndex : range.lowerBound
            return originalIndex(start)..<originalIndex(range.upperBound)
        }.sorted { $0.lowerBound < $1.lowerBound }

        var result = ""
        result.reserveCapacity(text.utf8.count + 32)
        var cursor = text.startIndex
        for range in codeRanges where range.lowerBound >= cursor {
            result += escapeHTML(text[cursor..<range.lowerBound])
            result += text[range]
            cursor = range.upperBound
        }
        result += escapeHTML(text[cursor...])
        return result
    }

    private func markdownSourceRange(
        _ position: AttributedString.MarkdownSourcePosition, in text: String, lines: [Substring]
    ) -> Range<String.Index>? {
        if let range = Range(position, in: text) { return range }
        // インデント付きブロックは末尾の空行を column 0 として報告する場合がある。
        guard position.endColumn == 0,
            position.startLine > 0, position.startLine <= lines.count,
            position.endLine > 0, position.endLine <= lines.count,
            position.startColumn > 0
        else { return nil }
        let line = lines[position.startLine - 1]
        guard
            let offset = line.utf8.index(
                line.utf8.startIndex, offsetBy: position.startColumn - 1, limitedBy: line.utf8.endIndex
            ), let start = String.Index(offset, within: text)
        else { return nil }
        let end = lines[position.endLine - 1].startIndex
        return start <= end ? start..<end : nil
    }

    private func containsHTMLSpecialByte<S: StringProtocol>(_ text: S) -> Bool {
        text.utf8.contains { htmlEntity(for: $0) != nil }
    }

    private func escapeHTML<S: StringProtocol>(_ text: S) -> String {
        guard containsHTMLSpecialByte(text) else { return String(text) }
        let utf8 = text.utf8
        var output: [UInt8] = []
        output.reserveCapacity(utf8.count + 16)
        for byte in utf8 {
            if !appendHTMLEscapedByte(byte, to: &output) {
                output.append(byte)
            }
        }
        return String(decoding: output, as: UTF8.self)
    }

    private func appendHTMLEscapedByte(
        _ byte: UInt8, to output: inout [UInt8], escapingQuotes: Bool = true
    ) -> Bool {
        guard let entity = htmlEntity(for: byte, escapingQuotes: escapingQuotes) else { return false }
        output.append(contentsOf: entity.utf8)
        return true
    }

    private func htmlEntity(for byte: UInt8, escapingQuotes: Bool = true) -> String? {
        switch byte {
        case 0x26:  // &
            return "&amp;"
        case 0x3C:  // <
            return "&lt;"
        case 0x3E:  // >
            return "&gt;"
        case 0x22 where escapingQuotes:  // "
            return "&quot;"
        case 0x27 where escapingQuotes:  // '
            return "&#39;"
        default:
            return nil
        }
    }

    private func exportJSON(_ transcript: Transcript) throws -> String {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.prettyPrinted, .sortedKeys]
        encoder.dateEncodingStrategy = .iso8601
        let data = try encoder.encode(transcript)
        guard let string = String(data: data, encoding: .utf8) else {
            throw AppError.exportFailed("Failed to encode JSON as UTF-8.")
        }
        return string
    }

    private enum SubtitleFormat {
        case srt
        case vtt

        var header: [String]? {
            switch self {
            case .srt:
                return nil
            case .vtt:
                return ["WEBVTT", ""]
            }
        }

        var timestampSeparator: UInt8 {
            switch self {
            case .srt:
                return UInt8(ascii: ",")
            case .vtt:
                return UInt8(ascii: ".")
            }
        }

        var includeIndex: Bool {
            switch self {
            case .srt:
                return true
            case .vtt:
                return false
            }
        }

        var escapesHTMLEntities: Bool {
            switch self {
            case .srt:
                return false
            case .vtt:
                return true
            }
        }
    }

    private func exportSRT(_ transcript: Transcript) -> String {
        exportSubtitles(transcript, format: .srt)
    }

    private func exportVTT(_ transcript: Transcript) -> String {
        exportSubtitles(transcript, format: .vtt)
    }

    private func exportSubtitles(_ transcript: Transcript, format: SubtitleFormat) -> String {
        let segments =
            transcript.segments.isEmpty
            ? [fallbackSegment(for: transcript)]
            : transcript.segments

        var lines: [String] = format.header ?? []
        lines.reserveCapacity(lines.count + segments.count * (format.includeIndex ? 4 : 3))

        // 本文が空になるセグメントは空キューとして出さず、SRT の連番も詰める。
        var cueNumber = 0
        for segment in segments {
            guard segmentHasVisibleText(segment.text) else { continue }
            let text = sanitizeSubtitleText(segment.text, format: format)
            guard !text.isEmpty else { continue }
            cueNumber += 1
            let start = formatTimestamp(segment.startTime, separator: format.timestampSeparator)
            let end = formatTimestamp(segment.endTime, separator: format.timestampSeparator)
            if format.includeIndex {
                lines.append("\(cueNumber)")
            }
            lines.append("\(start) --> \(end)")
            lines.append(text)
            lines.append("")
        }

        return lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// SRT/VTT のキュー境界（空行）とタイムスタンプ区切り（`-->`）・制御文字を無害化し、
    /// 1 セグメント = 1 キューを保証する。VTT では WebVTT のタグ・実体記号もエスケープする。
    private func sanitizeSubtitleText(_ text: String, format: SubtitleFormat) -> String {
        let utf8 = text.utf8
        // 改行・制御文字・対象エスケープ文字を一切含まない典型行の高速パス。
        var isSimple = true
        for byte in utf8 {
            if byte < 0x20 || byte == 0x7F {
                if byte != 0x09 {
                    isSimple = false
                    break
                }
            } else if format.escapesHTMLEntities {
                if byte == 0x26 || byte == 0x3C || byte == 0x3E {
                    isSimple = false
                    break
                }
            } else if byte == 0x3E {
                // SRT の "-->" 検出のため '>' を含む場合のみ詳細パスへ進む。
                isSimple = false
                break
            }
        }
        if isSimple {
            let isBlank = text.unicodeScalars.allSatisfy { CharacterSet.whitespaces.contains($0) }
            return isBlank ? "" : text
        }

        var output: [UInt8] = []
        output.reserveCapacity(utf8.count)
        var currentLine: [UInt8] = []
        currentLine.reserveCapacity(min(utf8.count, 256))
        var hasEmittedLine = false

        func flushLine() {
            guard !currentLine.isEmpty else { return }
            let lineString = String(decoding: currentLine, as: UTF8.self)
            currentLine.removeAll(keepingCapacity: true)
            guard lineString.unicodeScalars.contains(where: { !CharacterSet.whitespaces.contains($0) }) else {
                return
            }
            if hasEmittedLine {
                output.append(0x0A)
            }
            hasEmittedLine = true
            appendSanitizedSubtitleLine(lineString, format: format, to: &output)
        }

        var iterator = utf8.makeIterator()
        var pendingByte: UInt8?
        while true {
            let byte: UInt8
            if let next = pendingByte {
                byte = next
                pendingByte = nil
            } else if let next = iterator.next() {
                byte = next
            } else {
                break
            }

            if byte == 0x0D {
                if let next = iterator.next(), next != 0x0A {
                    pendingByte = next
                }
                flushLine()
            } else if byte == 0x0A {
                flushLine()
            } else if byte == 0x09 || (byte >= 0x20 && byte != 0x7F) {
                currentLine.append(byte)
            }
        }
        flushLine()

        return String(decoding: output, as: UTF8.self)
    }

    private func appendSanitizedSubtitleLine(
        _ line: String, format: SubtitleFormat, to output: inout [UInt8]
    ) {
        if format.escapesHTMLEntities {
            for byte in line.utf8 {
                if !appendHTMLEscapedByte(byte, to: &output, escapingQuotes: false) {
                    output.append(byte)
                }
            }
        } else if line.contains("-->") {
            output.append(contentsOf: line.replacingOccurrences(of: "-->", with: "-- >").utf8)
        } else {
            output.append(contentsOf: line.utf8)
        }
    }

    /// segment が無い場合の字幕用フォールバック。
    /// 00:00:00 -> 00:00:00 の無効な区間ではなく、テキスト全体を
    /// 0 秒からざっくり 1 秒の区間として表示する（実時間が不明なため）。
    private func fallbackSegment(for transcript: Transcript) -> TranscriptSegment {
        TranscriptSegment(startTime: 0, endTime: 1, text: transcript.fullText)
    }

    private func formatTimestamp(_ time: TimeInterval, separator: UInt8) -> String {
        let totalMilliseconds = max(0, Int(time * 1000))
        let hours = totalMilliseconds / 3_600_000
        let minutes = (totalMilliseconds % 3_600_000) / 60_000
        let seconds = (totalMilliseconds % 60_000) / 1000
        let milliseconds = totalMilliseconds % 1000

        var bytes: [UInt8] = []
        bytes.reserveCapacity(12)
        if hours < 100 {
            appendTwoDigits(hours, to: &bytes)
        } else {
            bytes.append(contentsOf: String(hours).utf8)
        }
        bytes.append(UInt8(ascii: ":"))
        appendTwoDigits(minutes, to: &bytes)
        bytes.append(UInt8(ascii: ":"))
        appendTwoDigits(seconds, to: &bytes)
        bytes.append(separator)
        appendThreeDigits(milliseconds, to: &bytes)
        return String(decoding: bytes, as: UTF8.self)
    }

    private func appendTwoDigits(_ value: Int, to bytes: inout [UInt8]) {
        bytes.append(UInt8(ascii: "0") &+ UInt8(value / 10))
        bytes.append(UInt8(ascii: "0") &+ UInt8(value % 10))
    }

    private func appendThreeDigits(_ value: Int, to bytes: inout [UInt8]) {
        bytes.append(UInt8(ascii: "0") &+ UInt8(value / 100))
        bytes.append(UInt8(ascii: "0") &+ UInt8((value / 10) % 10))
        bytes.append(UInt8(ascii: "0") &+ UInt8(value % 10))
    }
}

extension ExportService: TranscriptExporting {}
