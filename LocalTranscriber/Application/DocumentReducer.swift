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
    let prefixHasNonWhitespace: Bool
    let suffixHasNonWhitespace: Bool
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

private func containsNonWhitespaceScalar(_ text: String) -> Bool {
    text.unicodeScalars.contains { !CharacterSet.whitespacesAndNewlines.contains($0) }
}

private struct SegmentBoundaryCache: Sendable {
    private(set) var baseText: String
    private(set) var startOffsets: [Int]
    private(set) var utf8Lengths: [Int]
    private(set) var hasNonWhitespace: [Bool]
    private var nonWhitespacePrefixCounts: [Int]
    private let canonicalText: String
    private let canonicalStartOffsets: [Int]
    private let emptySegmentsAreDeterminate: Bool
    let usesActualFullText: Bool

    var hasIndeterminateEmptySegments: Bool {
        usesActualFullText && !emptySegmentsAreDeterminate
    }

    init(transcript: Transcript) {
        let segmentTexts = transcript.segments.map(\.text)
        hasNonWhitespace = segmentTexts.map { containsNonWhitespaceScalar($0) }
        let canonical = Transcript.canonicalSegmentTextAndLocations(for: segmentTexts)
        canonicalText = canonical.text
        canonicalStartOffsets = canonical.locations.map(\.startUTF8Offset)
        if let lookup = transcript.locateSegmentTextOffsetsForEditing() {
            baseText = transcript.fullText
            usesActualFullText = true
            emptySegmentsAreDeterminate = lookup.emptySegmentsAreDeterminate
            startOffsets = lookup.locations.map(\.startUTF8Offset)
            utf8Lengths = lookup.locations.map(\.utf8Length)
        } else {
            baseText = canonical.text
            usesActualFullText = false
            emptySegmentsAreDeterminate = false
            startOffsets = canonical.locations.map(\.startUTF8Offset)
            utf8Lengths = canonical.locations.map(\.utf8Length)
        }
        var counts = [Int](repeating: 0, count: hasNonWhitespace.count + 1)
        for index in hasNonWhitespace.indices {
            counts[index + 1] = counts[index] + (hasNonWhitespace[index] ? 1 : 0)
        }
        nonWhitespacePrefixCounts = counts
    }

    var count: Int { startOffsets.count }

    func editingContext(
        for index: Int
    ) -> (prefix: Substring, suffix: Substring, replacementLocation: Transcript.SegmentTextLocation?) {
        // 非正規形では空セグメントの位置は仮置きなので、空セグメントの編集だけは
        // 正規形へフォールバックする。空でないセグメントは実際の本文中の位置を保持する。
        let canUseActualLocation = usesActualFullText && (emptySegmentsAreDeterminate || utf8Lengths[index] > 0)
        let text = canUseActualLocation ? baseText : canonicalText
        let offsets = canUseActualLocation ? startOffsets : canonicalStartOffsets
        let lowerBound = stringIndex(atUTF8Offset: offsets[index], in: text)
        let upperBound = stringIndex(atUTF8Offset: offsets[index] + utf8Lengths[index], in: text)
        let location =
            canUseActualLocation
            ? Transcript.SegmentTextLocation(
                startUTF8Offset: offsets[index],
                utf8Length: utf8Lengths[index]
            )
            : nil
        return (text[..<lowerBound], text[upperBound...], location)
    }

    func prefixHasNonWhitespace(before index: Int) -> Bool {
        nonWhitespacePrefixCounts[index] > 0
    }

    func suffixHasNonWhitespace(after index: Int) -> Bool {
        nonWhitespacePrefixCounts[nonWhitespacePrefixCounts.count - 1] - nonWhitespacePrefixCounts[index + 1] > 0
    }

    mutating func replaceSegment(
        at index: Int,
        utf8Length: Int,
        hasNonWhitespace segmentHasNonWhitespace: Bool,
        fullText newFullText: String
    ) {
        let delta = utf8Length - utf8Lengths[index]
        utf8Lengths[index] = utf8Length
        if delta != 0 {
            for following in (index + 1)..<startOffsets.count {
                startOffsets[following] += delta
            }
        }
        if hasNonWhitespace[index] != segmentHasNonWhitespace {
            let countDelta = segmentHasNonWhitespace ? 1 : -1
            for countIndex in (index + 1)..<nonWhitespacePrefixCounts.count {
                nonWhitespacePrefixCounts[countIndex] += countDelta
            }
            hasNonWhitespace[index] = segmentHasNonWhitespace
        }
        baseText = newFullText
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
            let isAlreadyApplied =
                !hadActiveSegmentDraft && state.transcriptText == text
                && (state.storedTranscript?.fullText ?? text) == text
            guard !isAlreadyApplied else { return .unchanged }
            _ = setDisplayedText(&state, text: text)
            guard state.storedTranscript != nil else { return .changed }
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
        transcript.segments.contains {
            !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private static func setDisplayedText(_ state: inout DocumentState, text: String) -> DocumentEffect {
        let currentText = state.transcriptText
        if text == currentText {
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
            draft.text = text
            state.activeSegmentDraft = draft
            state.hasSegmentTextEdits = true
            state.hasNonEmptyTranscriptText =
                draft.prefixHasNonWhitespace
                || draft.suffixHasNonWhitespace
                || containsNonWhitespaceScalar(text)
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
            prefixHasNonWhitespace: cache.prefixHasNonWhitespace(before: index),
            suffixHasNonWhitespace: cache.suffixHasNonWhitespace(after: index),
            replacementLocation: editingContext.replacementLocation
        )
        state.activeSegmentDraft = draft
        state.hasSegmentTextEdits = true
        state.hasNonEmptyTranscriptText =
            draft.prefixHasNonWhitespace
            || draft.suffixHasNonWhitespace
            || containsNonWhitespaceScalar(text)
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
        if preservedFullTextRange, state.segmentBoundaryCache?.hasIndeterminateEmptySegments == false {
            state.segmentBoundaryCache?.replaceSegment(
                at: draft.index,
                utf8Length: draft.text.utf8.count,
                hasNonWhitespace: containsNonWhitespaceScalar(draft.text),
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
