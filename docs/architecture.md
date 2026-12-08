# アーキテクチャ

Transnote（内部アプリ名: LocalTranscriber）は **SwiftUI + WhisperKit** のネイティブ macOS アプリ。
Python や Rust は採用しない。ローカル完結・オンデバイス処理が製品の約束で、通信はモデルダウンロードと更新確認（GitHub API）のみ。

> この文書は設計の**意図**だけを記述する。ファイル一覧や依存の現状は手動で保守しない。
> 強制ルール・検証入口の所在は `AGENTS.md` を参照（単一の情報源はそちらに置く）。

## 層構造

```text
LocalTranscriber/
├─ LocalTranscriberApp.swift  # composition root。依存の生成と配線だけを行う
├─ Presentation/              # SwiftUI View と薄い ViewModel。UIイベントを reducer へ渡す
├─ Application/               # use case、reducer（workflow/document/playback/feedback）、port(protocol)
├─ Domain/                    # 外部 I/O を持たない純粋な model/rule/value object
├─ Infrastructure/            # FileManager/UserDefaults/AppKit/AVFoundation の adapter
└─ Services/                  # 移行期の既存サービス。Application/Infrastructure へ段階的に編入する
```

依存の方向は `Presentation → Application → Domain` と `Infrastructure → Application`。
境界違反は architecture checker が blocking する。既存違反は baseline で exact-match 管理し、新規混入はできない。

## 状態設計

全状態を1つの巨大 enum に入れない。直交する4つの状態に分け、それぞれ Application 層の pure reducer で遷移を検証する。

- **Workflow state**（`WorkflowReducer`）: import / model download / transcription / export の排他・進捗・取消し
- **Document state**（`DocumentReducer`）: transcript、編集 draft、セグメント同期
- **Playback state**（`PlaybackReducer`）: 再生位置・状態
- **Feedback state**（`FeedbackReducer`）: inline error / critical error / toast

## 依存の注入

- `App`（composition root）だけが具象実装を生成し、Application の port(protocol) 越しに注入する。
- `AppSettings` / `SecurityScopedFileAccess` / `HistoryStore` 等の共有インスタンスは `SharedDependencies` で一元管理する。ウィンドウ状態を持つ依存（transcriber・player 等）はウィンドウごとに生成する。
- Presentation は具象 Service・`FileManager`・`AppDirectories`・AppKit を直接参照しない。

## 危険 API の封じ込め

- 時間経過: `SleepClock` port 経由に限定し、実装は Infrastructure の adapter に閉じ込める。
- ブロッキングな同期 I/O の actor 外実行: `offMainActor`（nonisolated async）。unstructured な detached task は製品コードでは使わない。
- これらの新規利用は CI で blocking される。

## 設計上の主要判断

### WhisperKit の隔離

WhisperKit を直接触るのは `WhisperKitTranscriber` のみ。モデル指定・進捗・キャンセル・エラー整形をここに閉じ込める。

### モデル管理

`ModelAvailabilityService`（索引キャッシュ）と `ModelDownloadService`（DL・整合性検証）は**同一インスタンスのキャッシュを共有**する。ダウンロード・削除の完了時に共有キャッシュを無効化するため、表示側は常に最新の状態を読む。

初期ラインナップ:

| 表示名 | 想定用途 |
| --- | --- |
| Tiny | 動作確認・高速プレビュー |
| Base | 軽量利用 |
| Small | 日常利用 |
| Large v3 (compressed) | 精度重視 |
| Large v3 Turbo | macOS 高性能機向け |

### Export

出力は WhisperKit 依存にせず自前で安定実装する（txt/md/json/srt/vtt）。ワードレベルタイムスタンプを要する字幕編集は v1.1 以降。

### プライバシー

- 文字起こしの途中本文をチェックポイントとして永続化しない（`scripts/test-checkpoint-privacy.py` で機械検証）。
- 一時音声・旧チェックポイントは起動時に除去し、設定画面から Imports/Models/一時音声をクリアできる。
