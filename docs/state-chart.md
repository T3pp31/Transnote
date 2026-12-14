<!-- GENERATED FILE: DO NOT EDIT MANUALLY. Run `python3 scripts/generate-state-chart.py` -->
# アプリケーション状態遷移図（State Chart）

`LocalTranscriber/Application/*Reducer.swift` から自動生成された直交 4 状態の遷移仕様です。
Reducer の Event / Effect を変更した場合は `python3 scripts/generate-state-chart.py` を実行して同期してください（`scripts/agent-verify --fast` がドリフトを検知します）。

## 1. WorkflowReducer（排他制御・進行中操作）

- 対象操作種別（`WorkflowOperationKind`）: `importing, transcription, modelDownload, modelDeletion`
- Event: `start`, `finish`, `cancel`
- Effect: `started`, `rejectedBusy`, `finished`, `cancelled`, `ignored`

```mermaid
stateDiagram-v2
    [*] --> Idle
    Idle --> Active : start(kind, id) / started
    Active --> Active : start(kind, id) / rejectedBusy(active)
    Active --> Idle : finish(matching kind, id) / finished
    Active --> Active : finish(mismatched) / ignored
    Active --> Idle : cancel(matching kind, id) / cancelled
    Idle --> Idle : finish or cancel / ignored
```

## 2. DocumentReducer（文字起こし本文・セグメント同期）

- Event: `setPartialTranscriptText`, `setBaselineTranscriptText`, `setEditingTranscript`, `restore`, `resetForNewContent`, `prepareTranscription`, `completeTranscription`, `updateFullText`, `updateSegmentText`, `commitExport`
- Effect: `changed`, `unchanged`

```mermaid
stateDiagram-v2
    [*] --> Empty
    Empty --> Empty : setPartialTranscriptText
    Empty --> Loaded : completeTranscription / restore
    Loaded --> SegmentDraft : updateSegmentText(id, text)
    SegmentDraft --> SegmentDraft : updateSegmentText(same id)
    SegmentDraft --> Loaded : updateFullText / commitExport / completeTranscription / restore
    Loaded --> Empty : prepareTranscription / resetForNewContent
    SegmentDraft --> Empty : prepareTranscription / resetForNewContent
```

## 3. PlaybackReducer（音声再生・一時停止）

- Event: `start`, `finish`, `updatePositionText`, `pause`, `resume`, `stop`, `setSegmentID`, `setPaused`, `setPositionText`
- Effect: `changed`, `unchanged`

```mermaid
stateDiagram-v2
    [*] --> Stopped
    Stopped --> Playing : start(segmentID, positionText)
    Playing --> Paused : pause
    Paused --> Playing : resume
    Playing --> Stopped : finish(matching segmentID) / stop
    Paused --> Stopped : stop / finish(matching segmentID)
```

## 4. FeedbackReducer（エラー・トースト表示）

- Event: `clearErrors`, `presentInline`, `presentCritical`, `dismissInline`, `dismissCritical`, `showToast`, `dismissToast`
- Effect: `changed`, `unchanged`

```mermaid
stateDiagram-v2
    [*] --> NoError
    NoError --> InlineError : presentInline(title, message, canRetry)
    NoError --> CriticalError : presentCritical(title, message)
    InlineError --> CriticalError : presentCritical (clears inline)
    CriticalError --> InlineError : presentInline (clears critical)
    InlineError --> NoError : dismissInline / clearErrors
    CriticalError --> NoError : dismissCritical / clearErrors
```
