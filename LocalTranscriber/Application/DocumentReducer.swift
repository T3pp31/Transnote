import Foundation

struct DocumentState: Sendable {
    fileprivate(set) var storedTranscriptText = ""
    fileprivate(set) var isTranscriptTextSyncedToStoredTranscript = false
    fileprivate(set) var storedTranscript: Transcript?
    fileprivate(set) var baselineTranscriptText = ""
    fileprivate(set) var isEditingTranscript = false
    fileprivate(set) var hasSegmentTextEdits = false
    fileprivate(set) var hasNonEmptyTranscriptText = false

    fileprivate var activeSegmentDraft: ActiveSegmentDraft?
    fileprivate var segmentBoundaryCache: SegmentBoundaryCache?

    /// 表示テキストの実効値を決める唯一の規則。
    /// `transcriptText`・`isTranscriptTextEmpty`・`currentTranscript` はこの分岐結果だけを参照し、判定を個別に再実装しない。
    private var effectiveTranscriptText: EffectiveTranscriptText {
        guard isTranscriptTextSyncedToStoredTranscript else { return .text(storedTranscriptText) }
        if let draft = activeSegmentDraft {
            return .segmentDraft(draft)
        }
        return .text(storedTranscript?.fullText ?? storedTranscriptText)
    }

    var transcriptText: String {
        switch effectiveTranscriptText {
        case .text(let text):
            return text
        case .segmentDraft(let draft):
            return draft.fullText
        }
    }

    var currentTranscript: Transcript? {
        guard var transcript = storedTranscript else { return nil }
        if case .segmentDraft(let draft) = effectiveTranscriptText {
            transcript.segments[draft.index].text = draft.text
            transcript.fullText = draft.fullText
        }
        return transcript
    }

    var hasTranscript: Bool {
        storedTranscript != nil
    }

    var displaySegments: [TranscriptSegment]? {
        storedTranscript?.segments
    }

    var activeSegmentDraftID: UUID? {
        activeSegmentDraft?.id
    }

    var activeSegmentDraftText: String? {
        activeSegmentDraft?.text
    }

    /// `transcriptText.isEmpty` と同値。セグメント編集中も全文を組み立てずに判定する。
    var isTranscriptTextEmpty: Bool {
        switch effectiveTranscriptText {
        case .text(let text):
            return text.isEmpty
        case .segmentDraft(let draft):
            return draft.isFullTextEmpty
        }
    }
}

/// `DocumentState` の表示テキストの取得元。セグメント編集中は全文を必要になるまで組み立てない。
private enum EffectiveTranscriptText {
    case text(String)
    case segmentDraft(ActiveSegmentDraft)
}

enum DocumentEvent: Sendable {
    /// 文字起こし中の部分結果を表示する。Transcript 保持中は無視し、表示テキストだけが Transcript とずれる経路を作らない。
    case setPartialTranscriptText(String)
    case setBaselineTranscriptText(String)
    case setEditingTranscript(Bool)
    case restore(Transcript)
    case resetForNewContent
    case prepareTranscription
    /// 表示テキストと baseline は `Transcript.fullText` を正本とする。表示用の整形は `Transcript` へ適用してから渡す。
    case completeTranscription(Transcript)
    /// 全文編集。Transcript 保持中は `fullText` と `segments` へ同期する。
    case updateFullText(String)
    case updateSegmentText(id: UUID, text: String)
    case commitExport(Transcript)
}

enum DocumentEffect: Equatable, Sendable {
    case changed
    case unchanged
}

private struct ActiveSegmentDraft: Sendable {
    let id: UUID
    let index: Int
    var text: String
    let prefix: Substring
    let suffix: Substring
    let outsideHasNonWhitespace: Bool
    let replacementLocation: Transcript.SegmentTextLocation?

    var fullText: String {
        var combined = String()
        combined.reserveCapacity(prefix.utf8.count + text.utf8.count + suffix.utf8.count)
        combined.append(contentsOf: prefix)
        combined.append(text)
        combined.append(contentsOf: suffix)
        return combined
    }

    var isFullTextEmpty: Bool {
        prefix.isEmpty && text.isEmpty && suffix.isEmpty
    }
}

private func isNonWhitespaceScalar(_ scalar: Unicode.Scalar) -> Bool {
    !CharacterSet.whitespacesAndNewlines.contains(scalar)
}

private func nonWhitespaceScalarCount<S: StringProtocol>(_ text: S) -> Int {
    text.unicodeScalars.reduce(0) { count, scalar in
        count + (isNonWhitespaceScalar(scalar) ? 1 : 0)
    }
}

private func containsNonWhitespaceScalar<S: StringProtocol>(_ text: S) -> Bool {
    text.unicodeScalars.contains(where: isNonWhitespaceScalar)
}

private func isUTF8Identical(_ lhs: String, _ rhs: String) -> Bool {
    lhs.utf8.count == rhs.utf8.count && lhs.utf8.elementsEqual(rhs.utf8)
}

private struct SegmentBoundaryCache: Sendable {
    private(set) var baseText: String
    private(set) var baseStartOffsets: [Int]
    private(set) var utf8Lengths: [Int]
    private(set) var canonicalText: String
    private(set) var canonicalBaseStartOffsets: [Int]
    private var locationIsDeterminate: [Bool]
    private var segmentTexts: [String]
    private var segmentNonWhitespaceScalarCounts: [Int]
    private var actualNonWhitespaceScalarCount: Int
    private var canonicalNonWhitespaceScalarCount: Int
    private var utf8DeltaTree: [Int]
    let usesActualFullText: Bool

    init(transcript: Transcript) {
        segmentTexts = transcript.segments.map(\.text)
        utf8DeltaTree = Array(repeating: 0, count: segmentTexts.count + 1)
        segmentNonWhitespaceScalarCounts = segmentTexts.map(nonWhitespaceScalarCount)
        canonicalNonWhitespaceScalarCount = segmentNonWhitespaceScalarCounts.reduce(0, +)
        let canonical = Transcript.canonicalSegmentTextAndLocations(for: segmentTexts)
        canonicalText = canonical.text
        canonicalBaseStartOffsets = canonical.locations.map(\.startUTF8Offset)
        if let lookup = transcript.locateSegmentTextOffsetsForEditing() {
            baseText = transcript.fullText
            usesActualFullText = true
            locationIsDeterminate = lookup.locationIsDeterminate
            baseStartOffsets = lookup.locations.map(\.startUTF8Offset)
            utf8Lengths = lookup.locations.map(\.utf8Length)
            actualNonWhitespaceScalarCount = nonWhitespaceScalarCount(transcript.fullText)
        } else {
            baseText = canonical.text
            usesActualFullText = false
            locationIsDeterminate = Array(repeating: false, count: segmentTexts.count)
            baseStartOffsets = canonical.locations.map(\.startUTF8Offset)
            utf8Lengths = canonical.locations.map(\.utf8Length)
            actualNonWhitespaceScalarCount = canonicalNonWhitespaceScalarCount
        }
    }

    var count: Int { baseStartOffsets.count }

    func editingContext(
        for index: Int
    ) -> (
        prefix: Substring,
        suffix: Substring,
        outsideHasNonWhitespace: Bool,
        replacementLocation: Transcript.SegmentTextLocation?
    ) {
        // 位置が分かっているセグメントは実際の本文を範囲置換し、プレースホルダの
        // 空セグメントだけは最新のセグメント本文から正規形を組み立て直す。
        let canUseActualLocation = usesActualFullText && locationIsDeterminate[index]
        let text = canUseActualLocation ? baseText : canonicalText
        let startUTF8Offset = adjustedStartUTF8Offset(at: index, usesCanonicalText: !canUseActualLocation)
        let lowerBound = stringIndex(atUTF8Offset: startUTF8Offset, in: text)
        let upperBound = text.utf8.index(lowerBound, offsetBy: utf8Lengths[index])
        let location =
            canUseActualLocation
            ? Transcript.SegmentTextLocation(
                startUTF8Offset: startUTF8Offset,
                utf8Length: utf8Lengths[index]
            )
            : nil
        let totalNonWhitespaceScalarCount =
            canUseActualLocation ? actualNonWhitespaceScalarCount : canonicalNonWhitespaceScalarCount
        let outsideHasNonWhitespace =
            totalNonWhitespaceScalarCount - segmentNonWhitespaceScalarCounts[index] > 0
        return (text[..<lowerBound], text[upperBound...], outsideHasNonWhitespace, location)
    }

    mutating func replaceSegment(
        at index: Int,
        text newSegmentText: String,
        fullText newFullText: String
    ) {
        let oldUTF8Length = utf8Lengths[index]
        let utf8Length = newSegmentText.utf8.count
        let delta = utf8Length - oldUTF8Length
        let canonicalStartUTF8Offset = adjustedStartUTF8Offset(at: index, usesCanonicalText: true)
        let canonicalLowerBound = stringIndex(atUTF8Offset: canonicalStartUTF8Offset, in: canonicalText)
        let canonicalUpperBound = canonicalText.utf8.index(canonicalLowerBound, offsetBy: oldUTF8Length)
        canonicalText.replaceSubrange(canonicalLowerBound..<canonicalUpperBound, with: newSegmentText)
        let newNonWhitespaceScalarCount = nonWhitespaceScalarCount(newSegmentText)
        let nonWhitespaceDelta = newNonWhitespaceScalarCount - segmentNonWhitespaceScalarCounts[index]
        segmentNonWhitespaceScalarCounts[index] = newNonWhitespaceScalarCount
        actualNonWhitespaceScalarCount += nonWhitespaceDelta
        canonicalNonWhitespaceScalarCount += nonWhitespaceDelta
        utf8Lengths[index] = utf8Length
        segmentTexts[index] = newSegmentText
        // 範囲置換できた位置は、空になった後も確定済みのまま扱える。
        locationIsDeterminate[index] = true
        if delta != 0 {
            addUTF8Delta(delta, at: index)
        }
        baseText = newFullText
    }

    private func adjustedStartUTF8Offset(at index: Int, usesCanonicalText: Bool) -> Int {
        let baseOffsets = usesCanonicalText ? canonicalBaseStartOffsets : baseStartOffsets
        return baseOffsets[index] + utf8Delta(before: index)
    }

    private func utf8Delta(before index: Int) -> Int {
        var result = 0
        var treeIndex = index
        while treeIndex > 0 {
            result += utf8DeltaTree[treeIndex]
            treeIndex -= treeIndex & -treeIndex
        }
        return result
    }

    private mutating func addUTF8Delta(_ delta: Int, at index: Int) {
        var treeIndex = index + 1
        while treeIndex < utf8DeltaTree.count {
            utf8DeltaTree[treeIndex] += delta
            treeIndex += treeIndex & -treeIndex
        }
    }

    private func stringIndex(atUTF8Offset offset: Int, in text: String) -> String.Index {
        text.utf8.index(text.utf8.startIndex, offsetBy: offset)
    }
}

enum DocumentReducer {
    static func reduce(_ state: inout DocumentState, event: DocumentEvent) -> DocumentEffect {
        switch event {
        case .setPartialTranscriptText(let text):
            guard state.storedTranscript == nil else { return .unchanged }
            return setDisplayedText(&state, text: text)
        case .setBaselineTranscriptText(let text):
            guard state.baselineTranscriptText != text else { return .unchanged }
            state.baselineTranscriptText = text
            return .changed
        case .setEditingTranscript(let isEditing):
            guard state.isEditingTranscript != isEditing else { return .unchanged }
            state.isEditingTranscript = isEditing
            return .changed
        case .restore(let transcript), .completeTranscription(let transcript):
            setTranscript(&state, transcript: transcript)
            state.baselineTranscriptText = transcript.fullText
            _ = setDisplayedText(&state, text: transcript.fullText)
            state.isEditingTranscript = !hasPlayableSegments(in: transcript)
            state.hasSegmentTextEdits = false
            return .changed
        case .resetForNewContent:
            state.isEditingTranscript = false
            state.hasSegmentTextEdits = false
            setTranscript(&state, transcript: nil)
            state.baselineTranscriptText = ""
            _ = setDisplayedText(&state, text: "")
            return .changed
        case .prepareTranscription:
            state.isEditingTranscript = false
            state.hasSegmentTextEdits = false
            _ = setDisplayedText(&state, text: "")
            setTranscript(&state, transcript: nil)
            return .changed
        case .updateFullText(let text):
            let hadActiveSegmentDraft = state.activeSegmentDraft != nil
            commitActiveSegmentDraftIfNeeded(&state)
            // TextEditor の Binding と onChange は同じ全文を続けて送るため、Transcript へ同期済みの全文は再適用しない。
            let storedTranscriptMatches = state.storedTranscript.map { isUTF8Identical($0.fullText, text) }
            let isAlreadyApplied =
                !hadActiveSegmentDraft && isUTF8Identical(state.transcriptText, text)
                && (storedTranscriptMatches ?? true)
            guard !isAlreadyApplied else { return .unchanged }
            _ = setDisplayedText(&state, text: text)
            guard state.storedTranscript != nil else { return .changed }
            // ドラフト確定で既に同じ全文へ同期済みなら、キャッシュ済み境界を残す。
            guard storedTranscriptMatches != true else { return .changed }
            state.storedTranscript?.applyFullTextEdit(text)
            state.segmentBoundaryCache = nil
            return .changed
        case .updateSegmentText(let id, let text):
            return updateSegmentText(&state, id: id, text: text)
        case .commitExport(let transcript):
            setTranscript(&state, transcript: transcript)
            state.baselineTranscriptText = transcript.fullText
            _ = setDisplayedText(&state, text: transcript.fullText)
            state.hasNonEmptyTranscriptText = containsNonWhitespaceScalar(transcript.fullText)
            return .changed
        }
    }

    static func hasPlayableSegments(in transcript: Transcript) -> Bool {
        transcript.segments.contains { containsNonWhitespaceScalar($0.text) }
    }

    private static func setDisplayedText(_ state: inout DocumentState, text: String) -> DocumentEffect {
        let currentText = state.transcriptText
        if isUTF8Identical(text, currentText) {
            return .unchanged
        }
        commitActiveSegmentDraftIfNeeded(&state)
        state.isTranscriptTextSyncedToStoredTranscript = false
        state.storedTranscriptText = text
        state.hasNonEmptyTranscriptText = containsNonWhitespaceScalar(text)
        return .changed
    }

    private static func setTranscript(_ state: inout DocumentState, transcript: Transcript?) {
        if state.isTranscriptTextSyncedToStoredTranscript {
            state.storedTranscriptText = state.transcriptText
            state.isTranscriptTextSyncedToStoredTranscript = false
        }
        state.activeSegmentDraft = nil
        state.segmentBoundaryCache = nil
        state.storedTranscript = transcript
    }

    private static func updateSegmentText(_ state: inout DocumentState, id: UUID, text: String) -> DocumentEffect {
        guard state.storedTranscript != nil else { return .unchanged }

        if var draft = state.activeSegmentDraft, draft.id == id {
            guard !draft.text.utf8.elementsEqual(text.utf8) else { return .unchanged }
            draft.text = text
            state.activeSegmentDraft = draft
            state.hasSegmentTextEdits = true
            state.hasNonEmptyTranscriptText =
                draft.outsideHasNonWhitespace || containsNonWhitespaceScalar(text)
            return .changed
        }

        guard let index = state.storedTranscript?.segments.firstIndex(where: { $0.id == id }) else {
            return .unchanged
        }

        commitActiveSegmentDraftIfNeeded(&state)
        let cache = currentSegmentBoundaryCache(&state)

        if !state.isTranscriptTextSyncedToStoredTranscript {
            state.storedTranscriptText = ""
            state.isTranscriptTextSyncedToStoredTranscript = true
        }

        let editingContext = cache.editingContext(for: index)
        let draft = ActiveSegmentDraft(
            id: id,
            index: index,
            text: text,
            prefix: editingContext.prefix,
            suffix: editingContext.suffix,
            outsideHasNonWhitespace: editingContext.outsideHasNonWhitespace,
            replacementLocation: editingContext.replacementLocation
        )
        state.activeSegmentDraft = draft
        state.hasSegmentTextEdits = true
        state.hasNonEmptyTranscriptText =
            draft.outsideHasNonWhitespace || containsNonWhitespaceScalar(text)
        return .changed
    }

    private static func commitActiveSegmentDraftIfNeeded(_ state: inout DocumentState) {
        guard let draft = state.activeSegmentDraft, var storedTranscript = state.storedTranscript else { return }
        let preservedFullTextRange = storedTranscript.applySegmentTextEdit(
            at: draft.index,
            newText: draft.text,
            preservingLocation: draft.replacementLocation
        )
        state.storedTranscript = storedTranscript
        if preservedFullTextRange {
            state.segmentBoundaryCache?.replaceSegment(
                at: draft.index,
                text: draft.text,
                fullText: storedTranscript.fullText
            )
        } else {
            state.segmentBoundaryCache = nil
        }
        state.activeSegmentDraft = nil
    }

    private static func currentSegmentBoundaryCache(_ state: inout DocumentState) -> SegmentBoundaryCache {
        let segments = state.storedTranscript?.segments ?? []
        if let cache = state.segmentBoundaryCache, cache.count == segments.count {
            return cache
        }
        let cache = SegmentBoundaryCache(transcript: state.storedTranscript!)
        state.segmentBoundaryCache = cache
        return cache
    }

}
