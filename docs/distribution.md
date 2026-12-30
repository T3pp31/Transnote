# 配布運用

Transnote の Release ビルド、DMG 作成、GitHub Releases 公開は GitHub Actions で自動化しています。通常のリリースは **Developer ID 署名・公証を必須** とし、未署名リリースは明示的な opt-in がある場合のみ作成できます。署名・公証の秘密情報は保護された GitHub Environment `release` に置き、承認を経た Release ジョブだけが読めるようにします（[リリース保護](#リリース保護リポジトリ設定)）。

## 配布フロー概要

```text
vX.Y.Z タグ push または workflow_dispatch
  → Environment `release` の承認（required reviewers・deployment branch/tag ルール）
  → バージョン検証・main の祖先検証
  → 署名・公証用 Secrets の検証（明示的な未署名 opt-in 時を除く）
  → テスト
  → 実モデル取得・検出・ロードの必須テスト
  → Release archive
  → Transnote.app を取り出し
  → Transnote.app の Developer ID 署名・検証・Notarization・Staple（明示的な未署名 opt-in 時を除く）
  → SBOM 生成（Transnote-<version>.cdx.json）
  → DMG 作成（Transnote.app + インストール.command + Applications リンク）
  → DMG の Developer ID 署名・検証・Notarization・Staple（明示的な未署名 opt-in 時を除く）
  → 署名・公証状態の再検証（明示的な未署名 opt-in 時を除く）
  → SHA256 チェックサム生成
  → Build Provenance Attestation 生成（actions/attest-build-provenance）
  → GitHub Release へアップロード（DMG + .sha256 + SBOM、本文にハッシュ記載）
```

タグ・手動リリースのどちらでも、アーカイブ前に `ModelDownloadIntegrationTests` と `ModelAvailabilityPathTests/testWhisperKitLoadsFromDetectedModelFolder` を `RUN_MODEL_INTEGRATION_TESTS=1` で個別実行します。XCTest プロセスへは `TEST_RUNNER_RUN_MODEL_INTEGRATION_TESTS=1` を通して有効化フラグを渡します。Nightly の過去の結果ではなく、リリース対象のコードで tiny モデルの実取得・フォルダ検出・WhisperKit ロードを確認します。テスト失敗、セレクタ未検出、全件スキップ、結果解析失敗、120 分のタイムアウト時は配布に進みません。モデル配布元のネットワーク障害もリリースを止めるため、復旧後に再実行してください（実文字起こしや全モデルの品質を保証するテストではありません）。

GitHub Pages は `main` ブランチの `site/` 更新時に自動デプロイされ、[releases/latest](https://github.com/T3pp31/Transnote/releases/latest) へ誘導します。

## 共通の Xcode バージョン

CI・Release・Nightly は `Config/toolchain.plist` の `XcodeVersion` を共通で使用します。更新時はこの値を変更してください（`major.minor` または `major.minor.patch` 形式）。`scripts/read-xcode-version.py` が設定を読み、各ワークフローの Xcode 選択とキャッシュキーに同じ値を渡します。リポジトリ変数の追加設定は不要です。

```bash
python3 scripts/read-xcode-version.py
```

## GitHub Secrets

Developer ID 署名と Notarization には、[Apple Developer Program](https://developer.apple.com/programs/) への加入後、以下の GitHub Secrets が必要です。これらは Repository secrets ではなく、Environment `release` の **Environment secrets** として登録してください（理由と手順は [リリース保護](#リリース保護リポジトリ設定)）。workflow の `HAS_SIGNING_SECRETS` / `HAS_NOTARIZATION_SECRETS` 判定は `secrets` コンテキストを参照するため、Environment secrets でも同じように機能します。タグリリース、および明示的な未署名 opt-in のない `workflow_dispatch` では、これらの secrets が揃っていない場合はビルド前に失敗します。Release workflow は `Transnote.app` および配布用 DMG（`Transnote-<version>.dmg` / `Transnote.dmg`）の署名・検証・公証・Staple を自動実行します（明示的な未署名 opt-in 時を除く）。

| Secret 名 | 用途 |
| --- | --- |
| `MACOS_CERTIFICATE` | Base64 エンコードした Developer ID Application 証明書（`.p12`） |
| `MACOS_CERTIFICATE_PWD` | `.p12` 証明書のパスワード |
| `MACOS_CERTIFICATE_IDENTITY` | `codesign --sign` に渡す署名 ID（例: `Developer ID Application: ...`） |
| `APPLE_API_KEY` | 公証（`notarytool`）に使用する App Store Connect API キー（`.p8` の内容全文） |
| `APPLE_API_KEY_ID` | App Store Connect API キーの Key ID |
| `APPLE_API_ISSUER` | App Store Connect API キーの Issuer ID |

公証には Apple ID の App 用パスワードではなく App Store Connect API key を使います。これは、パスワードを `notarytool` のプロセス引数へ渡さないためです。workflow は `.p8` の内容を runner 上の権限 600 の一時ファイルへ書き出し、`notarytool` 終了後に削除します。

Developer ID 署名・Apple 公証なしで意図的に配布する場合は、`workflow_dispatch` の `allow_unsigned_release=true` を明示的に有効化してください。タグ push からはこの例外を有効化できません。承認ルールを設定している場合は、この場合も Environment `release` の承認が必要です。書き出したアプリには ad-hoc 署名を付けてバンドルを検証しますが、これは配布元を証明するものではありません。配布物の整合性・出所は SHA256 チェックサムと GitHub Build Provenance Attestation で確認できます。

## リリース保護（リポジトリ設定）

Release workflow は次の防御を workflow 内で行います。

- checkout 前に、バージョン入力を `v` 接頭辞付きの正当なタグ名だけに正規化・検証する（`Resolve release version` ステップ）。
- checkout したコミットが `main` の祖先であることを `git merge-base --is-ancestor` で検証し、未マージのコミットをビルドしない（`Verify release commit is on main` ステップ）。
- 生の secrets は署名・公証を行うステップの `env` にだけ渡し、ジョブ全体には有無を表す真偽値だけを共有する。

ただし、タグ push では **タグが指すコミットの workflow 定義** が使われます。上記の検証を削除した改変 workflow を含むコミットにタグを付ければ、検証は実行されません。そのため、秘密情報を守る最終的な境界は workflow の外、つまりリポジトリ設定に置きます。Release ジョブは `environment: release` を固定名で参照しており、Environment secrets はこの environment を参照するジョブにしか渡りません。以下は PR では変更できないため、リポジトリ管理者が設定してください。

1. **Environment `release` を作成し、保護ルールを設定する**（Settings → Environments → New environment）。未作成のまま workflow が実行されると保護ルールのない environment が自動作成されるため、先に作成してください。
   - **Required reviewers**: リリース承認者を登録する。承認されるまでジョブは開始せず、secrets も渡されません。可能なら **Prevent self-review** も有効にします。
   - **Deployment branches and tags**: **Selected branches and tags** を選び、タグ `v*.*.*` とブランチ `main` だけを許可する。`main` は「手動リリース」を `main` の workflow 定義から実行するためのもので、それ以外のブランチから `workflow_dispatch` した実行は environment に入れず失敗します。
   - **Allow administrators to bypass configured protection rules** は無効にします。
2. **署名・公証 secrets を Environment secrets へ移す**: 上記 [GitHub Secrets](#github-secrets) の 6 件を Environment `release` の Environment secrets に登録し、**Repository secrets と Organization secrets から同名の値を削除** します。environment を参照しない改変 workflow は Environment secrets を読めませんが、リポジトリや Organization に残した secrets は読めてしまいます。
3. **リリースタグを tag ruleset で保護する**（Settings → Rules → Rulesets → New tag ruleset）。Target tags に `v*.*.*` を指定し、**Restrict creations**・**Restrict updates**・**Restrict deletions**・**Block force pushes** を有効にして、Bypass list にはリリース担当（Repository admin など）だけを入れます。write 権限のユーザーやトークンが `main` 未マージのコミットへリリースタグを付けて workflow を起動することを防ぎます。
4. **`main` のブランチ保護** で PR レビューを必須にし、`main` 上の workflow 定義がレビュー済みであることを保証します。

設定後の確認:

- Settings → Environments → `release` に Required reviewers と Deployment branches and tags のルールが表示される。
- Settings → Secrets and variables → Actions の Repository secrets（および Organization secrets）に `MACOS_CERTIFICATE` などの 6 件が残っていない。
- 許可していないブランチから Release を `workflow_dispatch` すると、environment の保護ルールで拒否される。

## リリース手順

### タグからリリース

```bash
git tag v0.1.0
git push origin v0.1.0
```

`v*.*.*` 形式のタグ push で `.github/workflows/release.yml` が起動します。ジョブは Environment `release` の承認待ちになるため、承認者が Actions の実行画面の **Review deployments** から承認してください。タグの作成は tag ruleset の bypass 権限を持つリリース担当が行います。

### 手動リリース

1. GitHub の **Actions → Release → Run workflow** を開き、**Use workflow from** で `main` を選ぶ
2. `version` に `v0.1.0` 形式のタグ名を入力する（タグが指すコミットは `main` の祖先である必要があります）
3. Developer ID 署名・Apple 公証なしで配布する場合は `allow_unsigned_release` を有効にする
4. Environment `release` に承認ルールがある場合は、承認者が **Review deployments** から承認する
5. workflow 完了後、GitHub Releases に `Transnote-<version>.dmg` が添付される

## ローカル補助スクリプト

| スクリプト | 用途 |
| --- | --- |
| `scripts/export-release-app.sh` | `.xcarchive` から `Transnote.app` を取り出す |
| `scripts/create-dmg.sh` | `Transnote.app` から `Transnote-<version>.dmg` を作成 |
| `scripts/release-security-notice.sh` | `SIGNED` / `NOTARIZED` に応じた署名案内（Release 本文・DMG README 共通） |
| `scripts/generate-sbom.sh` | Syft で CycloneDX JSON 形式の SBOM を生成 |
| `scripts/install-transnote.command` | DMG 同梱用インストールスクリプト（旧版削除→新版配置） |
| `Config/distribution.plist` | 配布時のアプリ名・旧名・インストールスクリプト名 |
| `Config/sbom.plist` | SBOM 生成設定（Syft バージョン・出力形式・パス） |

配布物のアプリ名の正本は `Config/distribution.plist` の `AppName` です。Release workflow のアプリ名・archive パス、export、DMG、Release / CI の SBOM ファイル名と Release の既定スキャン対象はこの値を参照します。`Config/sbom.plist` にはアプリ名を定義せず、`{AppName}` を使って出力名を指定します（`generate-sbom.sh --config` で SBOM 設定を差し替えた場合も同様）。Xcode の製品名やユーザー向けドキュメントの改名は別途必要です。

### archive の例

```bash
xcodebuild archive \
  -project LocalTranscriber.xcodeproj \
  -scheme LocalTranscriber \
  -configuration Release \
  -destination 'generic/platform=macOS' \
  -archivePath build/Transnote.xcarchive \
  CODE_SIGNING_ALLOWED=NO \
  -derivedDataPath DerivedData
```

### export / DMG の例

```bash
./scripts/export-release-app.sh \
  --archive build/Transnote.xcarchive \
  --output build/release

./scripts/create-dmg.sh \
  --app build/release/Transnote.app \
  --version 0.1.0 \
  --output build/dist
```

DMG 内の `初めにお読みください.txt` は `Config/dmg-gatekeeper-readme.txt` から生成し、署名案内のプレースホルダーを共通スクリプトで埋め込みます。Release workflow は署名・公証の成功時に設定した `SIGNED` / `NOTARIZED` をそのまま利用します。ローカルでは未設定なら未署名として案内します。署名済みアプリをパッケージする場合は、実際の状態に応じて `SIGNED=1`、公証済みなら加えて `NOTARIZED=1` を環境変数で渡してください。

### SBOM の例

CI では `Package.resolved`（宣言依存のロックファイル）を Ubuntu 上で、Release では配布用 `Transnote.app` を macOS 上でスキャンします。Whisper モデルなどランタイムで取得するコンポーネントは SBOM 対象外です。`generate-sbom.sh` は macOS では PlistBuddy、Linux では python3 + plistlib で `Config/sbom.plist` と `Config/distribution.plist` を読みます。`--print AppName` は配布設定の値を返し、その他の `--print` キーは従来どおり SBOM 設定の値を返します。

```bash
# CI 相当（依存ロックのみ）
./scripts/generate-sbom.sh --mode ci

# Release 相当（.app が必要）
./scripts/generate-sbom.sh --mode release --version 0.1.0
```

生成物は `build/sbom/` に出力されます。CI では artifact `sbom-cyclonedx` として保存されます（保持 30 日）。

`generate-sbom.sh` は生成後に CycloneDX の `library` 型 `components` が 1 件以上あることを検証し、0 件の場合は非ゼロ終了で CI / Release を失敗させます（Syft の退行やスキャン失敗で空 SBOM が artifact に残るのを防ぐ）。

## Pages の有効化

初回のみ、リポジトリ設定で GitHub Pages の Source を **GitHub Actions** に設定してください。以降は `pages.yml` が `site/` をデプロイします。

## 成果物

| ファイル | 説明 |
| --- | --- |
| `Transnote-<version>.dmg` | アプリを格納した配布用 DMG |
| `Transnote.dmg` | 最新版向けエイリアス DMG（内容は versioned と同一） |
| `Transnote-<version>.dmg.sha256` | versioned DMG の SHA256 チェックサム |
| `Transnote.dmg.sha256` | latest DMG の SHA256 チェックサム |
| `Transnote-<version>.cdx.json` | CycloneDX JSON 形式の SBOM（配布バイナリベース、Release 添付） |
| `Transnote-sbom.cdx.json` | CycloneDX JSON 形式の SBOM（依存ロックベース、CI artifact） |
| `Transnote.app` | Bundle ID `com.transnote.LocalTranscriber` |
| `インストール.command` | DMG 内のワンクリックインストーラー（旧版を削除してから配置） |
| `初めにお読みください.txt` | ビルドの署名・公証状態と、警告が表示された場合のインストール手順 |
| `distribution.plist` | DMG 内に同梱される配布設定（インストールスクリプトが参照） |

## ユーザー向け注意

明示的な未署名リリースを許可した場合、アプリは初回起動時に macOS の Gatekeeper 警告が出ることがあります。**インストール.command** も同様に、ダブルクリックでは「開いていません」とブロックされる場合があります。右クリック → 開く でも通らないことがあるため、DMG 内の `初めにお読みください.txt` または [docs/install.md](install.md) の **ターミナル実行手順**（`bash` での実行）を案内してください。

インストールスクリプトは DMG の SHA256 検証を通過した後、旧バージョンへ触れる前にステージ上のアプリを検証します。破損または改ざんされたコード署名（`codesign --verify --deep --strict` が失敗しつつ署名情報が存在する状態）を検出した場合はインストールを中止します。Gatekeeper（`spctl --assess --type execute`）を通過しないビルドも既定では中止し、検疫属性を自動除去しません。利用者がビルド内容を確認して明示的に許容する場合のみ `TRANSNOTE_ALLOW_UNNOTARIZED=1` を付けて再実行でき、その場合だけ配置後の対象アプリに限定して `com.apple.quarantine` 属性を除去します。

同じインストール先への多重起動は、インストール先の `.transnote-install.lock` ディレクトリで拒否します。ロックは処理の終了時（失敗時は旧版の復元後）に解放されます。強制終了（SIGKILL）や電源断でロックが残った場合は、すべてのインストール処理が終了していることを確認してから、このロックディレクトリを手動で削除して再実行してください。

## 検証コマンド

```bash
# ダウンロード後の整合性・来歴確認（ユーザー向け）
shasum -a 256 -c Transnote-0.1.0.dmg.sha256
gh attestation verify Transnote-0.1.0.dmg --repo T3pp31/Transnote

# 署名・公証済みビルドの検証
codesign --verify --deep --strict --verbose=2 build/release/Transnote.app
spctl --assess --type execute --verbose build/release/Transnote.app
xcrun stapler validate build/dist/Transnote-0.1.0.dmg

# SBOM の妥当性確認（開発者向け）
# generate-sbom.sh 実行時にも library components の件数チェックが行われる
jq -e '[.components[]? | select(.type == "library")] | length > 0' build/sbom/Transnote-sbom.cdx.json

hdiutil verify Transnote-0.1.0.dmg
ls -la build/release/Transnote.app/Contents/MacOS/Transnote

# DMG 内容の確認
MOUNT_DIR="$(mktemp -d)"
hdiutil attach Transnote-0.1.0.dmg -mountpoint "$MOUNT_DIR"
ls -la "$MOUNT_DIR"
# Transnote.app, インストール.command, 初めにお読みください.txt, distribution.plist, Applications があること
hdiutil detach "$MOUNT_DIR"
```
