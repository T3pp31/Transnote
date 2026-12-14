import Foundation

enum WorkflowOperationKind: String, Equatable, Sendable {
    case importing
    case transcription
    case modelDownload
    case modelDeletion
}

struct WorkflowOperation: Equatable, Sendable {
    let kind: WorkflowOperationKind
    let id: UUID
}

struct WorkflowState: Equatable, Sendable {
    fileprivate(set) var activeOperation: WorkflowOperation?

    init() {}

    var isIdle: Bool {
        activeOperation == nil
    }
}

enum WorkflowEvent: Equatable, Sendable {
    case start(kind: WorkflowOperationKind, id: UUID)
    case finish(kind: WorkflowOperationKind, id: UUID)
    case cancel(kind: WorkflowOperationKind, id: UUID)
}

enum WorkflowEffect: Equatable, Sendable {
    case started
    case rejectedBusy(active: WorkflowOperationKind)
    case finished
    case cancelled
    case ignored
}

enum WorkflowReducer {
    static func reduce(_ state: inout WorkflowState, event: WorkflowEvent) -> WorkflowEffect {
        switch event {
        case .start(let kind, let id):
            if let activeOperation = state.activeOperation {
                return .rejectedBusy(active: activeOperation.kind)
            }
            state.activeOperation = WorkflowOperation(kind: kind, id: id)
            return .started

        case .finish(let kind, let id):
            guard let activeOperation = state.activeOperation else {
                return .ignored
            }
            guard activeOperation.kind == kind, activeOperation.id == id else {
                return .ignored
            }
            state.activeOperation = nil
            return .finished

        case .cancel(let kind, let id):
            guard let activeOperation = state.activeOperation else {
                return .ignored
            }
            guard activeOperation.kind == kind, activeOperation.id == id else {
                return .ignored
            }
            state.activeOperation = nil
            return .cancelled
        }
    }
}
