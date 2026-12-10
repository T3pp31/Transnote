# AGENTS.md

このリポジトリのルールは **自然言語ではなく決定論的な仕組みで強制する**。
禁止・強制したいルールができたら、まず compiler / lint / architecture checker / test / CLI で表現する。ここに書くのは機械化できない人間の判断と環境制約のみ。

## 検証の入口

- 変更後の基本検証: `scripts/agent-verify --fast`（アーキテクチャ・Feature Map・State Chart・多言語キー・Web サイト等の静的検証）
- 機能単位のテスト実行: `scripts/agent-verify --feature <feature-id>`（`docs/feature-map.yml` の ID から対象 `XCTestCase` を解決して実行）
- フル検証 / UI テスト（要 Xcode）: `scripts/agent-verify --full` / `scripts/agent-verify --ui-test`
- PR 作成前: macOS で `scripts/agent-verify --ui-test` を全件実行し、失敗を解消してから PR を作成する。Xcode / UI Automation が使えない環境では PR を作成せず、実行可能な環境へ引き継ぐかユーザーへ明示する。
- 各チェックの目的と修正指針: `scripts/agent-verify --explain <check>`

## 決定論的な強制の所在

- 層境界・禁止依存・singleton・危険並行処理/タイマー・言い訳/プレースホルダコメント: `Config/architecture.json` + `scripts/check-architecture.py`（`Config/architecture-baseline.json` は 0 件維持）
- 機能一覧とテスト対応: `docs/feature-map.yml` + `scripts/check-feature-map.py`
- Reducer 状態遷移図・不変条件: `docs/state-chart.md`（`scripts/generate-state-chart.py --check`）+ `LocalTranscriberTests/ReducerPropertyTests.swift`
- UI テストの構造参照: `LocalTranscriber/Presentation/AccessibilityID.swift`（表示文字列ではなく識別子を参照）
- PR CI の XCTest / UI E2E 実行範囲: `scripts/run-tests.sh` + `scripts/test-run-tests.py`（`ci` モードは UI E2E を含む）
- フォーマット: `.github/swift-format.json` + `scripts/check-swift-format.sh`
- xcodeproj 同期: `scripts/generate_xcodeproj.py`

## 人間の判断が必要な領域

- ユーザー向け日本語コピーのトーンと一貫性（プライバシー・信頼に関わる表現は特に慎重に）
- ローカル完結・オンデバイス処理という製品の約束を損なわないか（通信はモデル DL と更新確認のみ）
- 配布物の署名・notarization・インストーラの安全性に関わる変更

## 環境の制約

- macOS 専用アプリ。XCTest / XCUITest の実行にはフル Xcode が必要（Command Line Tools のみの環境では `--fast`・`swift-format`・`swiftc -parse` まで）。
- XCUITest では日本語表示文字列ではなく `AccessibilityID` を使用する（macOS メニューバー項目など SwiftUI で識別子を付与できない要素を除く）。
