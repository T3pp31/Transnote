# AGENTS.md

このリポジトリのルールは **自然言語ではなく決定論的な仕組みで強制する**。
何かを禁止・強制したくなったら、まず compiler / lint / architecture checker / test / CLI で表現できないか考えること。ここに書くのは、それでも残る人間の判断だけである。

## 検証の入口

- 変更後は `scripts/agent-verify --fast` を実行する（Linux で動く静的検証の全量）。
- macOS では `scripts/agent-verify --full`（XCTest・swift-format を含む）。
- 各検証の意味と修正指針は `scripts/agent-verify --explain <check>` を参照。
- 影響する機能は `docs/feature-map.yml` の feature id で特定し、対応する XCTestCase を確認する。

## 決定論的な強制の所在（自然言語ルールの代わりに機械が強制するもの）

- 層境界・禁止依存・singleton・危険並行処理 API・プレースホルダコメント: `Config/architecture.json` + `scripts/check-architecture.py`（CI blocking）
- 既存違反の許容範囲: `Config/architecture-baseline.json`（exact-match。新規違反は混入できない）
- フォーマット: `.github/swift-format.json` + CI の format check
- xcodeproj のソース一覧: `scripts/generate_xcodeproj.py`（再生成ゲート）

## 人間の判断が必要な領域

- ユーザーに見える日本語 copy のトーンと一貫性（プライバシー・信頼に関わる表現は特に慎重に）
- ローカル完結・オンデバイス処理という製品の約束を損なわないか（通信はモデル DL と更新確認のみ）
- 配布物の署名・notarization・インストーラの安全性に関わる変更

## 環境の制約

- このアプリは macOS 専用。Linux ではコンパイルできず、アプリの実行検証は macOS の XCTest / XCUITest で行う。
- UI 表示文字列（日本語）への依存は脆いため、UI 検証では状態や構造を優先して確認する。
