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
    /// 改行結合の正規形では、空セグメントも区切り改行の間に幅 0 で配置する。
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
    /// 改行結合と一致する通常形では空セグメントも確定的に配置し、対応付けられない履歴は nil を返す。
    /// 通常形でない本文の空セグメントは挿入位置が一意に決まらないため、同様に nil を返して
    /// 呼び出し側に改行結合の正規形を再構築させる。
    func locateSegmentTextOffsets() -> [SegmentTextLocation]? {
        locateSegmentTextOffsets(allowingPlaceholderEmptySegments: false)?.locations
    }

    /// セグメント編集用の位置情報。非正規形では空セグメントに仮の幅 0 位置を入れ、
    /// 空でないセグメントの位置だけでも本文側の範囲置換へ使えるようにする。
    /// `locationIsDeterminate` が false の位置はプレースホルダなので、編集対象が空なら
    /// 改行結合の正規形側へフォールバックしなければならない。
    /// 非正規形で空でないセグメントの順序付き対応付けが一意でないときは nil を返す。
    func locateSegmentTextOffsetsForEditing()
        -> (locations: [SegmentTextLocation], locationIsDeterminate: [Bool])?
    {
        locateSegmentTextOffsets(allowingPlaceholderEmptySegments: true)
    }

    private func locateSegmentTextOffsets(
        allowingPlaceholderEmptySegments: Bool
    ) -> (locations: [SegmentTextLocation], locationIsDeterminate: [Bool])? {
        guard !segments.isEmpty else { return ([], []) }

        let canonical = Self.canonicalSegmentTextAndLocations(for: segments.map(\.text))
        if Self.isUTF8Identical(fullText, canonical.text) {
            return (canonical.locations, Array(repeating: true, count: segments.count))
        }

        guard hasUniqueOrderedNonemptySegmentAssignment() else { return nil }

        var locations: [SegmentTextLocation] = []
        var locationIsDeterminate: [Bool] = []
        locations.reserveCapacity(segments.count)
        locationIsDeterminate.reserveCapacity(segments.count)
        var searchStart = fullText.startIndex
        var currentUTF8Offset = 0
        for segment in segments {
            let length = segment.text.utf8.count
            if segment.text.isEmpty {
                guard allowingPlaceholderEmptySegments else { return nil }
                locations.append(SegmentTextLocation(startUTF8Offset: currentUTF8Offset, utf8Length: 0))
                locationIsDeterminate.append(false)
                continue
            }
            guard let range = exactUTF8Range(of: segment.text, in: fullText, from: searchStart) else {
                return nil
            }
            let gap = fullText.utf8.distance(from: searchStart, to: range.lowerBound)
            let startOffset = currentUTF8Offset + gap
            locations.append(SegmentTextLocation(startUTF8Offset: startOffset, utf8Length: length))
            locationIsDeterminate.append(true)
            currentUTF8Offset = startOffset + length
            searchStart = range.upperBound
        }
        return (locations, locationIsDeterminate)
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
        setSegmentText(newText, at: index)
        if let location {
            let utf8Count = fullText.utf8.count
            let startOffset = location.startUTF8Offset
            let length = location.utf8Length
            if startOffset >= 0, length >= 0, startOffset <= utf8Count, length <= utf8Count - startOffset {
                let lowerBound = fullText.utf8.index(fullText.utf8.startIndex, offsetBy: startOffset)
                let upperBound = fullText.utf8.index(lowerBound, offsetBy: length)
                let replacementRange = lowerBound..<upperBound
                let currentText = fullText[replacementRange]
                if Self.isUTF8Identical(String(currentText), oldText) {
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
            setSegmentText(normalized, at: 0)
            return
        }

        if normalized.isEmpty {
            for index in segments.indices {
                setSegmentText("", at: index)
            }
            return
        }

        let lines = normalized.components(separatedBy: "\n")
        if lines.count > 1 {
            syncMultilineText(lines)
        } else {
            syncSingleLineText(normalized)
        }
    }

    /// 本文が変わるセグメントだけを書き戻す。同じ値の代入でも `segments` の共有バッファが
    /// 複製（COW）されるため、全件同期の経路でも未変更セグメントには代入しない。
    /// `segments` の本文を更新する経路では必ずこのヘルパーを使う。
    private mutating func setSegmentText(_ text: String, at index: Int) {
        guard !Self.isUTF8Identical(segments[index].text, text) else { return }
        segments[index].text = text
    }

    private mutating func syncMultilineText(_ lines: [String]) {
        let oldCount = segments.count
        let newCount = lines.count

        if newCount == oldCount {
            for index in 0..<oldCount {
                setSegmentText(lines[index], at: index)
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

        // 正規化形式だけが変わったアンカー行も、セグメント本文は編集後のバイト列へ揃える。
        // 位置の確定には Unicode 上等価な行を使い、保存する表現は UTF-8 完全一致で管理する。
        for offset in 0..<prefix {
            setSegmentText(lines[offset], at: offset)
        }
        for offset in 0..<suffix {
            setSegmentText(lines[newCount - suffix + offset], at: oldCount - suffix + offset)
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
                setSegmentText(existing.isEmpty ? inserted : "\(existing)\n\(inserted)", at: prefix - 1)
            } else {
                let existing = segments[0].text
                setSegmentText(existing.isEmpty ? inserted : "\(inserted)\n\(existing)", at: 0)
            }
            return
        }

        if newMidCount == 0 {
            for index in oldMidStart..<oldMidEnd {
                setSegmentText("", at: index)
            }
            return
        }

        if newMidCount >= oldMidCount {
            for offset in 0..<(oldMidCount - 1) {
                setSegmentText(lines[newMidStart + offset], at: oldMidStart + offset)
            }
            let remainingStart = newMidStart + oldMidCount - 1
            setSegmentText(lines[remainingStart..<newMidEnd].joined(separator: "\n"), at: oldMidEnd - 1)
        } else {
            for offset in 0..<newMidCount {
                setSegmentText(lines[newMidStart + offset], at: oldMidStart + offset)
            }
            for index in (oldMidStart + newMidCount)..<oldMidEnd {
                setSegmentText("", at: index)
            }
        }
    }

    private mutating func syncSingleLineText(_ text: String) {
        let totalCount = text.count
        let (weights, totalWeight) = singleLineDistributionWeights()

        var cursorIndex = text.startIndex
        var cursorOffset = 0
        var cumulativeWeight = 0.0
        for index in segments.indices {
            if index == segments.count - 1 {
                let slice = cursorIndex < text.endIndex ? text[cursorIndex...] : Substring()
                setSegmentText(slice.trimmingCharacters(in: .whitespaces), at: index)
                break
            }

            cumulativeWeight += weights[index]
            let idealOffset = min(
                totalCount,
                max(
                    cursorOffset,
                    Self.idealSplitOffset(
                        totalCount: totalCount, cumulativeWeight: cumulativeWeight, totalWeight: totalWeight)
                )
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
            setSegmentText(slice.trimmingCharacters(in: .whitespaces), at: index)
            cursorIndex = splitIndex
            cursorOffset = splitOffset
            while cursorIndex < text.endIndex && text[cursorIndex].isWhitespace {
                text.formIndex(after: &cursorIndex)
                cursorOffset += 1
            }
        }
    }

    /// 単一行テキストを各セグメントへ配分する重み。本文があれば文字数、無ければ発話時間を使う。
    /// 時刻が NaN・無限大や加算オーバーフローで合計が有限の正数にならない場合は均等配分にする。
    private func singleLineDistributionWeights() -> (weights: [Double], total: Double) {
        let useTextWeights = segments.contains { !$0.text.isEmpty }
        var weights: [Double] = []
        weights.reserveCapacity(segments.count)
        var totalWeight = 0.0
        for segment in segments {
            let weight =
                useTextWeights
                ? max(Double(segment.text.count), 1.0)
                : max(segment.endTime - segment.startTime, 0.001)
            weights.append(weight)
            totalWeight += weight
        }
        guard totalWeight.isFinite, totalWeight > 0 else {
            return (Array(repeating: 1.0, count: segments.count), Double(segments.count))
        }
        return (weights, totalWeight)
    }

    /// 累積重みに対応する理想の分割位置（文字数）。`Int` へ変換する前に有限値かつ `0...totalCount` に収める。
    private static func idealSplitOffset(totalCount: Int, cumulativeWeight: Double, totalWeight: Double) -> Int {
        var scaled = Double(totalCount) * cumulativeWeight / totalWeight
        if !scaled.isFinite {
            // 文字数との積だけがオーバーフローする極端な重みでは、比率を先に求める。
            scaled = Double(totalCount) * (cumulativeWeight / totalWeight)
        }
        guard scaled.isFinite else { return 0 }
        return Int(min(max(scaled, 0), Double(totalCount)).rounded())
    }

    private static func isUTF8Identical(_ lhs: String, _ rhs: String) -> Bool {
        lhs.utf8.count == rhs.utf8.count && lhs.utf8.elementsEqual(rhs.utf8)
    }

    private func exactUTF8Range(
        of needle: String,
        in text: String,
        from startIndex: String.Index
    ) -> Range<String.Index>? {
        guard !needle.isEmpty else { return nil }
        var searchStart = startIndex
        while searchStart < text.endIndex {
            guard let candidate = text.range(of: needle, range: searchStart..<text.endIndex) else {
                return nil
            }
            let matched = text[candidate]
            if Self.isUTF8Identical(String(matched), needle) {
                return candidate
            }
            searchStart = text.index(after: candidate.lowerBound)
        }
        return nil
    }

    /// 空でないセグメントを順序どおり重ならずに `fullText` へ対応付ける方法が 1 通りだけか調べる。
    /// 先頭から選ぶ最小配置と末尾から選ぶ最大配置が一致するときだけ一意であり、
    /// 2 通り以上あれば先頭一致を選ぶ探索が本文だけの重複箇所を誤って編集対象にし得るため拒否する。
    private func hasUniqueOrderedNonemptySegmentAssignment() -> Bool {
        let fullTextData = Data(fullText.utf8)
        let needles = segments.filter { !$0.text.isEmpty }.map { Data($0.text.utf8) }
        guard !needles.isEmpty else { return true }

        var characterBoundaryOffsets = [Bool](repeating: false, count: fullText.utf8.count + 1)
        var characterBoundaryOffset = 0
        for character in fullText {
            characterBoundaryOffsets[characterBoundaryOffset] = true
            characterBoundaryOffset += character.utf8.count
        }
        characterBoundaryOffsets[characterBoundaryOffset] = true

        func hasCharacterBoundaries(_ range: Range<Int>) -> Bool {
            characterBoundaryOffsets[range.lowerBound] && characterBoundaryOffsets[range.upperBound]
        }

        func forwardRange(of needle: Data, from lowerBound: Int) -> Range<Int>? {
            var searchStart = lowerBound
            while searchStart <= fullTextData.count,
                let candidate = fullTextData.range(of: needle, in: searchStart..<fullTextData.count)
            {
                if hasCharacterBoundaries(candidate) { return candidate }
                searchStart = candidate.lowerBound + 1
            }
            return nil
        }

        func backwardRange(of needle: Data, before upperBound: Int) -> Range<Int>? {
            var searchEnd = upperBound
            while searchEnd >= needle.count,
                let candidate = fullTextData.range(of: needle, options: [.backwards], in: 0..<searchEnd)
            {
                if hasCharacterBoundaries(candidate) { return candidate }
                searchEnd = candidate.upperBound - 1
            }
            return nil
        }

        var forwardOffsets: [Int] = []
        forwardOffsets.reserveCapacity(needles.count)
        var lowerBound = 0
        for needle in needles {
            guard let range = forwardRange(of: needle, from: lowerBound) else { return false }
            forwardOffsets.append(range.lowerBound)
            lowerBound = range.upperBound
        }

        var backwardOffsets = Array(repeating: 0, count: needles.count)
        var upperBound = fullTextData.count
        for index in needles.indices.reversed() {
            let needle = needles[index]
            guard needle.count <= upperBound, let range = backwardRange(of: needle, before: upperBound) else {
                return false
            }
            backwardOffsets[index] = range.lowerBound
            upperBound = range.lowerBound
        }
        return forwardOffsets == backwardOffsets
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
