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

    var transcriptText: String {
        if isTranscriptTextSyncedToStoredTranscript {
            if let draft = activeSegmentDraft {
                return draft.fullText
            }
            return storedTranscript?.fullText ?? storedTranscriptText
        }
        return storedTranscriptText
    }

    var currentTranscript: Transcript? {
        guard var transcript = storedTranscript else { return nil }
        if let draft = activeSegmentDraft {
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

    var isTranscriptTextEmpty: Bool {
        if isTranscriptTextSyncedToStoredTranscript {
            if let draft = activeSegmentDraft {
                return draft.prefix.isEmpty && draft.text.isEmpty && draft.suffix.isEmpty
            }
            return storedTranscript?.fullText.isEmpty ?? storedTranscriptText.isEmpty
        }
        return storedTranscriptText.isEmpty
    }
}

enum DocumentEvent: Sendable {
    case setTranscriptText(String)
    case setTranscript(Transcript?)
    case setBaselineTranscriptText(String)
    case setEditingTranscript(Bool)
    case restore(Transcript)
    case resetForNewContent
    case prepareTranscription
    case completeTranscription(Transcript, presentedText: String)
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

    var fullText: String {
        var combined = String()
        combined.reserveCapacity(prefix.utf8.count + text.utf8.count + suffix.utf8.count)
        combined.append(contentsOf: prefix)
        combined.append(text)
        combined.append(contentsOf: suffix)
        return combined
    }
}

private struct SegmentBoundaryCache: Sendable {
    private(set) var joinedText: String
    private(set) var startOffsets: [Int]
    private(set) var utf8Lengths: [Int]
    private(set) var hasNonWhitespace: [Bool]

    init(segmentTexts: [String], hasNonWhitespace: [Bool]) {
        var joined = String()
        var startOffsets: [Int] = []
        var utf8Lengths: [Int] = []
        startOffsets.reserveCapacity(segmentTexts.count)
        utf8Lengths.reserveCapacity(segmentTexts.count)
        for (index, text) in segmentTexts.enumerated() {
            if index > 0 {
                joined.append("\n")
            }
            startOffsets.append(joined.utf8.count)
            utf8Lengths.append(text.utf8.count)
            joined.append(text)
        }
        self.joinedText = joined
        self.startOffsets = startOffsets
        self.utf8Lengths = utf8Lengths
        self.hasNonWhitespace = hasNonWhitespace
    }

    var count: Int { startOffsets.count }

    func prefix(before index: Int) -> Substring {
        joinedText[..<stringIndex(atUTF8Offset: startOffsets[index])]
    }

    func suffix(after index: Int) -> Substring {
        joinedText[stringIndex(atUTF8Offset: startOffsets[index] + utf8Lengths[index])...]
    }

    func prefixHasNonWhitespace(before index: Int) -> Bool {
        hasNonWhitespace[..<index].contains(true)
    }

    func suffixHasNonWhitespace(after index: Int) -> Bool {
        hasNonWhitespace[(index + 1)...].contains(true)
    }

    mutating func replaceSegment(
        at index: Int,
        utf8Length: Int,
        hasNonWhitespace segmentHasNonWhitespace: Bool,
        joinedText newJoinedText: String
    ) {
        let delta = utf8Length - utf8Lengths[index]
        utf8Lengths[index] = utf8Length
        if delta != 0 {
            for following in (index + 1)..<startOffsets.count {
                startOffsets[following] += delta
            }
        }
        hasNonWhitespace[index] = segmentHasNonWhitespace
        joinedText = newJoinedText
    }

    private func stringIndex(atUTF8Offset offset: Int) -> String.Index {
        joinedText.utf8.index(joinedText.utf8.startIndex, offsetBy: offset)
    }
}

enum DocumentReducer {
    static func reduce(_ state: inout DocumentState, event: DocumentEvent) -> DocumentEffect {
        switch event {
        case .setTranscriptText(let text):
            return setTranscriptText(&state, text: text)
        case .setTranscript(let transcript):
            setTranscript(&state, transcript: transcript)
            return .changed
        case .setBaselineTranscriptText(let text):
            guard state.baselineTranscriptText != text else { return .unchanged }
            state.baselineTranscriptText = text
            return .changed
        case .setEditingTranscript(let isEditing):
            guard state.isEditingTranscript != isEditing else { return .unchanged }
            state.isEditingTranscript = isEditing
            return .changed
        case .restore(let transcript):
            setTranscript(&state, transcript: transcript)
            state.baselineTranscriptText = transcript.fullText
            _ = setTranscriptText(&state, text: transcript.fullText)
            state.isEditingTranscript = !hasPlayableSegments(in: transcript)
            state.hasSegmentTextEdits = false
            return .changed
        case .resetForNewContent:
            state.isEditingTranscript = false
            state.hasSegmentTextEdits = false
            setTranscript(&state, transcript: nil)
            state.baselineTranscriptText = ""
            _ = setTranscriptText(&state, text: "")
            return .changed
        case .prepareTranscription:
            state.isEditingTranscript = false
            state.hasSegmentTextEdits = false
            _ = setTranscriptText(&state, text: "")
            setTranscript(&state, transcript: nil)
            return .changed
        case .completeTranscription(let transcript, let presentedText):
            setTranscript(&state, transcript: transcript)
            state.baselineTranscriptText = presentedText
            _ = setTranscriptText(&state, text: presentedText)
            state.isEditingTranscript = !hasPlayableSegments(in: transcript)
            state.hasSegmentTextEdits = false
            return .changed
        case .updateFullText(let text):
            commitActiveSegmentDraftIfNeeded(&state)
            _ = setTranscriptText(&state, text: text)
            guard var transcript = state.currentTranscript else { return .changed }
            transcript.applyFullTextEdit(text)
            setTranscript(&state, transcript: transcript)
            return .changed
        case .updateSegmentText(let id, let text):
            return updateSegmentText(&state, id: id, text: text)
        case .commitExport(let transcript):
            setTranscript(&state, transcript: transcript)
            state.baselineTranscriptText = transcript.fullText
            _ = setTranscriptText(&state, text: transcript.fullText)
            state.hasNonEmptyTranscriptText = containsNonWhitespaceScalar(transcript.fullText)
            return .changed
        }
    }

    static func hasPlayableSegments(in transcript: Transcript) -> Bool {
        transcript.segments.contains {
            !$0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        }
    }

    private static func setTranscriptText(_ state: inout DocumentState, text: String) -> DocumentEffect {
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
            if let draft = state.activeSegmentDraft {
                state.storedTranscriptText = draft.fullText
            } else {
                state.storedTranscriptText = state.storedTranscript?.fullText ?? state.storedTranscriptText
            }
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

        let draft = ActiveSegmentDraft(
            id: id,
            index: index,
            text: text,
            prefix: cache.prefix(before: index),
            suffix: cache.suffix(after: index),
            prefixHasNonWhitespace: cache.prefixHasNonWhitespace(before: index),
            suffixHasNonWhitespace: cache.suffixHasNonWhitespace(after: index)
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
        let fullText = draft.fullText
        storedTranscript.segments[draft.index].text = draft.text
        storedTranscript.fullText = fullText
        state.storedTranscript = storedTranscript
        state.segmentBoundaryCache?.replaceSegment(
            at: draft.index,
            utf8Length: draft.text.utf8.count,
            hasNonWhitespace: containsNonWhitespaceScalar(draft.text),
            joinedText: fullText
        )
        state.activeSegmentDraft = nil
    }

    private static func currentSegmentBoundaryCache(_ state: inout DocumentState) -> SegmentBoundaryCache {
        let segments = state.storedTranscript?.segments ?? []
        if let cache = state.segmentBoundaryCache, cache.count == segments.count {
            return cache
        }
        let texts = segments.map(\.text)
        let cache = SegmentBoundaryCache(
            segmentTexts: texts,
            hasNonWhitespace: texts.map { containsNonWhitespaceScalar($0) }
        )
        state.segmentBoundaryCache = cache
        return cache
    }

    private static func containsNonWhitespaceScalar(_ text: String) -> Bool {
        text.unicodeScalars.contains { !CharacterSet.whitespacesAndNewlines.contains($0) }
    }
}
