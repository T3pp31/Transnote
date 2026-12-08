# Transnote

macOS 向けのオンデバイス文字起こしアプリ。ローカルの音声ファイルを WhisperKit で処理し、結果を画面表示・エクスポートする。音声データは端末内で完結し、クラウドへ送信しない。ネットワークは Whisper モデルのダウンロードとアップデート確認時のみ使用する。

内部アプリ名は LocalTranscriber、公開名は Transnote。現在のバージョンは **v0.1.5**。

<p align="center">
  <img src="Transnote.png" alt="Transnote" width="128" height="128">
</p>

## ダウンロード

| 方法 | リンク |
| --- | --- |
| 最新版 DMG | [GitHub Releases (latest)](https://github.com/T3pp31/Transnote/releases/latest) |
| 配布ページ | [GitHub Pages](https://t3pp31.github.io/Transnote/) |

> ⚠️ **初回起動時に「マルウェア」という警告が出ることがありますが、これはマルウェアではありません。**
> Transnote は Apple の有料開発者認証（署名）をせずに配布しているため、macOS の Gatekeeper が「マルウェアでないことを確認できない」と表示します。これは未署名アプリ共通の安全確認の通知で、ウイルス検出ではありません。「完了」で閉じて、下記の手順に進んでください。
>
> ※ この案内は **Transnote について**のものです。他のアプリで同様の警告が出たときは、そのアプリの配布元が信頼できるか必ず確認してください。

### インストール（要約）

未署名配布のため、**インストール.command** はダブルクリックや右クリック → 開く では実行できないことがあります。**ターミナルからの実行が確実です。**（Developer ID で署名・公証されたリリースでは、通常のドラッグ&ドロップおよび起動フローが利用できます。）

1. [GitHub Releases](https://github.com/T3pp31/Transnote/releases/latest) から `Transnote.dmg` と `Transnote.dmg.sha256` を同じフォルダにダウンロードし、必要に応じて整合性を確認する:

```bash
cd ~/Downloads
shasum -a 256 -c Transnote.dmg.sha256
```

2. DMG を開き、**初めにお読みください.txt** を読む
3. ターミナルで次を実行する（実行時に DMG の SHA256 も自動検証されます）:

```bash
bash "/Volumes/Transnote/インストール.command"
```

   Gatekeeper 評価を通過しないビルドではインストーラが停止します。配布元とチェックサムを確認し、リスクを許容できる場合だけ `TRANSNOTE_ALLOW_UNNOTARIZED=1` を先頭に付けて再実行してください（詳細: [docs/install.md](docs/install.md)）。

4. DMG を取り出す
5. 初回起動時に Gatekeeper 警告が出た場合は:
   - macOS 14 以前: Finderで Transnote を右クリック → **開く**
   - macOS 15 以降: **システム設定 → プライバシーとセキュリティ** で Transnote を **このまま開く**
6. 初回利用時に Whisper モデルをダウンロードする

詳細は [docs/install.md](docs/install.md) を参照。

## 主要機能

| 機能 | 説明 |
| --- | --- |
| ファイル選択・ドラッグ&ドロップ | wav / mp3 / m4a / flac に対応 |
| オンデバイス文字起こし | WhisperKit によるローカル処理 |
| モデル選択・ダウンロード | Tiny / Base / Small / Large v3 Turbo (compressed) / Large v3 Turbo |
| 言語選択 | Auto / Japanese / English |
| 進捗表示・キャンセル | 準備中〜文字起こし中の各フェーズを表示 |
| 結果表示・編集・コピー | 文字起こし結果をその場で編集可能 |
| セグメント再生 | タイムスタンプ付きセグメントの音声再生 |
| エクスポート | TXT / Markdown / JSON / SRT / VTT |
| アップデート確認 | 起動時に GitHub Releases を確認 |

## プライバシー

- 音声ファイルの内容は端末内で処理され、外部サーバーへ送信されない
- 文字起こし途中の本文をチェックポイントとしてディスクへ保存しない。一時音声チャンクは起動時と設定画面から削除できる
- ネットワークは Whisper モデルのダウンロードとアップデート確認時のみ使用する
- Whisper モデルはダウンロード後と読み込み前にピン留めした SHA256 マニフェストで検証する
- App Sandbox 上で動作する

## ステータス

| 項目 | 状態 |
| --- | --- |
| バージョン | v0.1.5 |
| UI/UX 改善 (v0.1.5) | [#114](https://github.com/T3pp31/Transnote/issues/114) で追跡、PR [#115](https://github.com/T3pp31/Transnote/pull/115)–[#132](https://github.com/T3pp31/Transnote/pull/132) 作成済み |
| 実装 | SwiftUI アプリ、テスト、CI 稼働中 |
| 配布 | 未署名 DMG（GitHub Actions → GitHub Releases / Pages） |

### 今後の予定

| バージョン | 内容 |
| --- | --- |
| v0.3 | 履歴、設定画面、長時間音声対応 |
| v0.4 | モデル管理の強化、エラー処理の改善 |
| v1.0 | 配布導線の安定化（署名は任意） |
| v1.1 | 動画対応、話者分離、録音 |

詳細は [docs/roadmap.md](docs/roadmap.md) を参照。

## 技術スタック

| 領域 | 技術 |
| --- | --- |
| UI | SwiftUI |
| 文字起こし | [WhisperKit](https://github.com/argmaxinc/argmax-oss-swift) 0.18.0（Package.resolved で固定） |
| 音声処理 | AVFoundation |
| 設定 | `Config/Defaults.plist` + UserDefaults |
| データ永続化 | ファイルシステム（`~/Library/Containers/com.transnote.LocalTranscriber/Data/Library/Application Support/LocalTranscriber/`） |
| テスト | XCTest |
| CI/CD | GitHub Actions（macOS 15, Xcode は [共通設定](Config/toolchain.plist) で固定） |
| 配布 | 未署名 DMG + `インストール.command` |

Python や Rust は採用しない。Xcode プロジェクトの再生成に Python 3 を使用する。

## 要件

| 項目 | バージョン |
| --- | --- |
| macOS | 14.0 以降 |
| Xcode | 16.0 以降（CI は [共通設定](Config/toolchain.plist) を使用） |

WhisperKit は `argmaxinc/argmax-oss-swift` の Swift Package として提供され、`LocalTranscriber.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved` でバージョン 0.18.0（revision `e2adabb`）に固定している。前提環境は公式 README に準拠する。

## プロジェクト構成

```text
Transnote/
├── LocalTranscriber/       # アプリ本体（Domain / Services / Presentation）
├── LocalTranscriberTests/  # 単体・統合テスト
├── Config/                 # アプリ設定・配布設定
├── docs/                   # 設計・運用ドキュメント
├── scripts/                # ビルド・配布スクリプト
├── site/                   # GitHub Pages ランディング
└── .github/workflows/      # CI / Release / Pages
```

## 開発者向けビルド

```bash
# Xcode プロジェクトを再生成する場合
python3 scripts/generate_xcodeproj.py

# テスト（署名なし）
xcodebuild test \
  -project LocalTranscriber.xcodeproj \
  -scheme LocalTranscriber \
  -destination 'platform=macOS' \
  CODE_SIGNING_ALLOWED=NO \
  -derivedDataPath DerivedData

# Debug ビルド
xcodebuild build \
  -project LocalTranscriber.xcodeproj \
  -scheme LocalTranscriber \
  -configuration Debug \
  -destination 'platform=macOS' \
  CODE_SIGNING_ALLOWED=NO
```

### サイト・アプリ共通の GitHub 設定

リポジトリ名・API ベース URL・ダウンロード用フォールバック URL・許可ホストは
`Config/github-config.json` で管理する。変更後は次を実行し、生成結果もコミットする。

```bash
python3 scripts/generate-site-config.py
python3 scripts/generate-site-config.py --check
```

生成対象は `site/app.js` の CONFIG ブロックと `Config/Defaults.plist` の
`ExpectedGitHubRepository`、`GitHubReleasesAPIURL`、`UpdateDownloadFallbackURL`、
`AllowedUpdateDownloadHosts`。API の latest URL はベース URL に `/releases/latest` を付加する。
plist のその他の設定は維持される。生成対象の設定は直接編集せず、JSON を更新する。
`--check` はファイルを書き換えずに生成漏れを検出し、PR の CI と Pages デプロイ時にも実行される。
生成処理の回帰テストは `python3 scripts/test-generate-site-config.py`（Release script tests にも含む）。

Release ビルドと DMG 作成は `v*.*.*` タグの push で GitHub Actions が自動実行する。通常のリリースには署名・公証用 GitHub Secrets が必要で、未署名リリースは `workflow_dispatch` の明示的な opt-in のみ許可される。運用詳細は [docs/distribution.md](docs/distribution.md) を参照。

## ドキュメント

| ファイル | 内容 |
| --- | --- |
| [docs/install.md](docs/install.md) | エンドユーザー向けインストール手順 |
| [docs/distribution.md](docs/distribution.md) | Release ビルド・DMG 配布の運用 |
| [docs/architecture.md](docs/architecture.md) | アプリ構成、モジュール設計、画面設計 |
| [docs/roadmap.md](docs/roadmap.md) | 実装フェーズ、スケジュール、拡張計画 |
| [docs/spec-v0.1.md](docs/spec-v0.1.md) | v0.1 の仕様とスコープ |

## 参考リンク

- [WhisperKit（argmax-oss-swift）](https://github.com/argmaxinc/argmax-oss-swift) — Swift Package、モデル管理、文字起こし API
- [WhisperKit ドキュメント](https://www.mintlify.com/explore/argmaxinc/WhisperKit) — ストリーミング、VAD、タイムスタンプ
- [macOS App Sandbox でのファイルアクセス](https://developer.apple.com/documentation/security/accessing-files-from-the-macos-app-sandbox) — Security-scoped bookmark 設計の参考
- [Developer ID](https://developer.apple.com/support/developer-id/) — Mac App Store 外配布時の署名・公証
