import Foundation

struct Transcript: Codable, Identifiable, Sendable {
    /// JSON エクスポートのスキーマバージョン。
    /// 将来のフィールド追加時はインクリメントする。
    static let currentSchemaVersion = 1

    let id: UUID
    let sourceFileName: String
    let language: String?
    let createdAt: Date
    var fullText: String
    var segments: [TranscriptSegment]
    /// 文字起こしに使用したモデル ID（モデル設定の `id`）。
    var modelID: String?
    /// 元音声ファイルの識別用フィンガープリント（SHA256）。
    var sourceFileFingerprint: String?
    /// 最後に編集された日時（未編集なら nil）。
    var updatedAt: Date?
    let schemaVersion: Int

    init(
        id: UUID = UUID(),
        sourceFileName: String,
        language: String? = nil,
        createdAt: Date = Date(),
        fullText: String = "",
        segments: [TranscriptSegment] = [],
        modelID: String? = nil,
        sourceFileFingerprint: String? = nil,
        updatedAt: Date? = nil,
        schemaVersion: Int = Transcript.currentSchemaVersion
    ) {
        self.id = id
        self.sourceFileName = sourceFileName
        self.language = language
        self.createdAt = createdAt
        self.fullText = fullText
        self.segments = segments
        self.modelID = modelID
        self.sourceFileFingerprint = sourceFileFingerprint
        self.updatedAt = updatedAt
        self.schemaVersion = schemaVersion
    }

    // 既存 JSON（schemaVersion なし）も読み込めるよう decodeIfPresent を使う。
    private enum CodingKeys: String, CodingKey {
        case id, sourceFileName, language, createdAt, fullText, segments, modelID, sourceFileFingerprint, updatedAt,
            schemaVersion
    }

    init(from decoder: Decoder) throws {
        let container = try decoder.container(keyedBy: CodingKeys.self)
        id = try container.decode(UUID.self, forKey: .id)
        sourceFileName = try container.decode(String.self, forKey: .sourceFileName)
        language = try container.decodeIfPresent(String.self, forKey: .language)
        createdAt = try container.decode(Date.self, forKey: .createdAt)
        fullText = try container.decode(String.self, forKey: .fullText)
        segments = try container.decode([TranscriptSegment].self, forKey: .segments)
        modelID = try container.decodeIfPresent(String.self, forKey: .modelID)
        sourceFileFingerprint = try container.decodeIfPresent(String.self, forKey: .sourceFileFingerprint)
        updatedAt = try container.decodeIfPresent(Date.self, forKey: .updatedAt)
        let rawSchemaVersion =
            try container.decodeIfPresent(Int.self, forKey: .schemaVersion) ?? Self.currentSchemaVersion
        guard rawSchemaVersion >= 1, rawSchemaVersion <= Self.currentSchemaVersion else {
            throw DecodingError.dataCorrupted(
                .init(
                    codingPath: container.codingPath,
                    debugDescription: "Unsupported schemaVersion: \(rawSchemaVersion)"
                )
            )
        }
        schemaVersion = rawSchemaVersion
    }

    /// `fullText` 内で各セグメント本文が占有する UTF-8 範囲。
    /// 空セグメントは直前の確定位置に幅 0 で配置する。
    struct SegmentTextLocation: Sendable {
        let startUTF8Offset: Int
        let utf8Length: Int
    }

    /// 改行結合した正規形本文と、各セグメントの UTF-8 位置を一度に構築する。
    static func canonicalSegmentTextAndLocations(
        for segmentTexts: [String]
    ) -> (text: String, locations: [SegmentTextLocation]) {
        var text = String()
        var locations: [SegmentTextLocation] = []
        locations.reserveCapacity(segmentTexts.count)
        var offset = 0
        for (index, segmentText) in segmentTexts.enumerated() {
            if index > 0 {
                text.append("\n")
                offset += 1
            }
            let length = segmentText.utf8.count
            locations.append(SegmentTextLocation(startUTF8Offset: offset, utf8Length: length))
            text.append(segmentText)
            offset += length
        }
        return (text, locations)
    }

    /// セグメント本文を `fullText` 内で順に探索し、編集時に本文側だけを置換できる範囲を返す。
    /// 改行結合と一致する通常形では空セグメントも確定的に配置し、対応付けられない履歴だけ nil を返す。
    func locateSegmentTextOffsets() -> [SegmentTextLocation]? {
        guard !segments.isEmpty else { return [] }

        let canonical = Self.canonicalSegmentTextAndLocations(for: segments.map(\.text))
        if fullText == canonical.text {
            return canonical.locations
        }

        var locations: [SegmentTextLocation] = []
        locations.reserveCapacity(segments.count)
        var searchStart = fullText.startIndex
        var currentUTF8Offset = 0
        for segment in segments {
            let length = segment.text.utf8.count
            if segment.text.isEmpty {
                return nil
            }
            guard let range = fullText.range(of: segment.text, range: searchStart..<fullText.endIndex) else {
                return nil
            }
            let gap = fullText.utf8.distance(from: searchStart, to: range.lowerBound)
            let startOffset = currentUTF8Offset + gap
            locations.append(SegmentTextLocation(startUTF8Offset: startOffset, utf8Length: length))
            currentUTF8Offset = startOffset + length
            searchStart = range.upperBound
        }
        return locations
    }

    /// セグメント編集を `segments` と `fullText` の両方へ一度に適用する。
    /// `fullText` 内の対応範囲が分かるときは空白や改行を保持し、分からない履歴だけ改行結合へ正規化する。
    /// 戻り値は `fullText` 側の範囲を保持して置換できたかどうか。
    @discardableResult
    mutating func applySegmentTextEdit(
        at index: Int,
        newText: String,
        preservingLocation location: SegmentTextLocation?
    ) -> Bool {
        guard segments.indices.contains(index) else { return false }
        let oldText = segments[index].text
        segments[index].text = newText
        if let location {
            let utf8Count = fullText.utf8.count
            let startOffset = location.startUTF8Offset
            let length = location.utf8Length
            if startOffset >= 0, length >= 0, startOffset <= utf8Count, length <= utf8Count - startOffset {
                let lowerBound = fullText.utf8.index(fullText.utf8.startIndex, offsetBy: startOffset)
                let upperBound = fullText.utf8.index(lowerBound, offsetBy: length)
                let replacementRange = lowerBound..<upperBound
                if fullText[replacementRange] == oldText {
                    fullText.replaceSubrange(replacementRange, with: newText)
                    return true
                }
            }
        }
        fullText = Self.canonicalSegmentTextAndLocations(for: segments.map(\.text)).text
        return false
    }

    /// Full Text の編集内容を `fullText` と `segments` の両方に同期する。
    /// タイムスタンプとセグメント ID を保持したまま、TXT と SRT/VTT/Markdown の食い違いを防ぐ。
    mutating func applyFullTextEdit(_ newText: String) {
        let normalized =
            newText
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "\r", with: "\n")
        fullText = normalized
        guard !segments.isEmpty else { return }
        if segments.count == 1 {
            segments[0].text = normalized
            return
        }

        if normalized.isEmpty {
            segments.removeAll()
            return
        }

        let lines = normalized.components(separatedBy: "\n")
        if lines.count > 1 {
            syncMultilineText(lines)
        } else {
            syncSingleLineText(normalized)
        }
    }

    private mutating func syncMultilineText(_ lines: [String]) {
        let oldCount = segments.count
        let newCount = lines.count

        if newCount == oldCount {
            for index in 0..<oldCount where segments[index].text != lines[index] {
                segments[index].text = lines[index]
            }
            return
        }

        // 変更されていない前後行をアンカーし、編集された中央区間のみを更新する。
        var prefix = 0
        while prefix < oldCount && prefix < newCount && segments[prefix].text == lines[prefix] {
            prefix += 1
        }
        var suffix = 0
        while suffix < (oldCount - prefix) && suffix < (newCount - prefix)
            && segments[oldCount - 1 - suffix].text == lines[newCount - 1 - suffix]
        {
            suffix += 1
        }

        let oldMidStart = prefix
        let oldMidEnd = oldCount - suffix
        let newMidStart = prefix
        let newMidEnd = newCount - suffix
        let oldMidCount = oldMidEnd - oldMidStart
        let newMidCount = newMidEnd - newMidStart

        if oldMidCount == 0 {
            let inserted = lines[newMidStart..<newMidEnd].joined(separator: "\n")
            if prefix > 0 {
                let existing = segments[prefix - 1].text
                segments[prefix - 1].text = existing.isEmpty ? inserted : "\(existing)\n\(inserted)"
            } else {
                let existing = segments[0].text
                segments[0].text = existing.isEmpty ? inserted : "\(inserted)\n\(existing)"
            }
            return
        }

        if newMidCount == 0 {
            for index in oldMidStart..<oldMidEnd {
                segments[index].text = ""
            }
            return
        }

        if newMidCount >= oldMidCount {
            for offset in 0..<(oldMidCount - 1) {
                let replacement = lines[newMidStart + offset]
                if segments[oldMidStart + offset].text != replacement {
                    segments[oldMidStart + offset].text = replacement
                }
            }
            let remainingStart = newMidStart + oldMidCount - 1
            let replacement = lines[remainingStart..<newMidEnd].joined(separator: "\n")
            if segments[oldMidEnd - 1].text != replacement {
                segments[oldMidEnd - 1].text = replacement
            }
        } else {
            for offset in 0..<newMidCount {
                let replacement = lines[newMidStart + offset]
                if segments[oldMidStart + offset].text != replacement {
                    segments[oldMidStart + offset].text = replacement
                }
            }
            for index in (oldMidStart + newMidCount)..<oldMidEnd where !segments[index].text.isEmpty {
                segments[index].text = ""
            }
        }
    }

    private mutating func syncSingleLineText(_ text: String) {
        let totalCount = text.count
        let useTextWeights = segments.contains { !$0.text.isEmpty }
        var weights: [Double] = []
        weights.reserveCapacity(segments.count)
        var totalWeight = 0.0
        let maximumElementWeight = Double.greatestFiniteMagnitude / Double(max(segments.count, 1)) / 2
        for segment in segments {
            let weight: Double
            if useTextWeights {
                weight = max(Double(segment.text.count), 1.0)
            } else {
                let duration = segment.endTime - segment.startTime
                weight = duration.isFinite ? min(max(duration, 0.001), maximumElementWeight) : 0.001
            }
            weights.append(weight)
            totalWeight += weight
        }
        if !totalWeight.isFinite || totalWeight <= 0 {
            weights = [Double](repeating: 1, count: segments.count)
            totalWeight = Double(segments.count)
        }

        var cursorIndex = text.startIndex
        var cursorOffset = 0
        var cumulativeWeight = 0.0
        for index in segments.indices {
            if index == segments.count - 1 {
                let slice = cursorIndex < text.endIndex ? text[cursorIndex...] : Substring()
                segments[index].text = slice.trimmingCharacters(in: .whitespaces)
                break
            }

            cumulativeWeight += weights[index]
            let ratio = Double(totalCount) * cumulativeWeight / totalWeight
            let proportionalOffset = ratio.isFinite ? Int(ratio.rounded()) : cursorOffset
            let idealOffset = min(
                totalCount,
                max(cursorOffset, proportionalOffset)
            )
            let idealIndex = text.index(cursorIndex, offsetBy: idealOffset - cursorOffset)
            let boundary = nearestWhitespaceBoundary(
                in: text,
                around: idealIndex,
                targetOffset: idealOffset,
                minOffset: cursorOffset,
                maxOffset: totalCount
            )
            let splitIndex = boundary?.index ?? idealIndex
            let splitOffset = boundary?.offset ?? idealOffset

            let slice = splitIndex > cursorIndex ? text[cursorIndex..<splitIndex] : Substring()
            let replacement = slice.trimmingCharacters(in: .whitespaces)
            if segments[index].text != replacement {
                segments[index].text = replacement
            }
            cursorIndex = splitIndex
            cursorOffset = splitOffset
            while cursorIndex < text.endIndex && text[cursorIndex].isWhitespace {
                text.formIndex(after: &cursorIndex)
                cursorOffset += 1
            }
        }
    }

    private func nearestWhitespaceBoundary(
        in text: String,
        around targetIndex: String.Index,
        targetOffset: Int,
        minOffset: Int,
        maxOffset: Int
    ) -> (index: String.Index, offset: Int)? {
        guard targetOffset > minOffset, targetOffset < maxOffset else { return nil }
        let maxRadius = min(8, max(1, (maxOffset - minOffset) / 4))
        var rightIndex = targetIndex
        var leftIndex = targetIndex
        for distance in 0...maxRadius {
            let rightOffset = targetOffset + distance
            if rightOffset < maxOffset {
                if distance > 0 {
                    rightIndex = text.index(after: rightIndex)
                }
                if text[rightIndex].isWhitespace {
                    return (rightIndex, rightOffset)
                }
            }
            let leftOffset = targetOffset - distance
            if distance > 0 && leftOffset > minOffset {
                leftIndex = text.index(before: leftIndex)
                if text[leftIndex].isWhitespace {
                    return (leftIndex, leftOffset)
                }
            }
        }
        return nil
    }
}

func containsNonWhitespaceScalar(_ text: String) -> Bool {
    text.unicodeScalars.contains { !CharacterSet.whitespacesAndNewlines.contains($0) }
}
