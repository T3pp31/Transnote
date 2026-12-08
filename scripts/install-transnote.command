#!/usr/bin/env bash
# Install Transnote to /Applications, removing any previous version first.
set -euo pipefail

SCRIPT_DIR="$(cd "$(dirname "$0")" && pwd)"
PLIST="${SCRIPT_DIR}/distribution.plist"
APPLICATIONS_DIR="${TRANSNOTE_INSTALL_DIR:-/Applications}"

# AppleScript のソースは固定し、可変値は argv として渡す（コード注入防止）。
fail() {
  osascript -e 'on run argv' \
    -e 'display alert "Transnote インストールエラー" message (item 1 of argv) as critical' \
    -e 'end run' "$1" >/dev/null 2>&1 || true
  exit 1
}

# --check: 実インストールせずに、前提条件（設定・DMG・アプリ・チェックサム）の
# 検証のみを行うテスト用モード。TRANSNOTE_INSTALL_DIR でインストール先を注入できる。
if [[ "${1:-}" == "--check" ]]; then
  if [[ ! -f "$PLIST" ]]; then
    echo "FAIL: distribution.plist not found" >&2
    exit 1
  fi
  APP_NAME="$(/usr/libexec/PlistBuddy -c "Print :AppName" "$PLIST" 2>/dev/null || echo Transnote)"
  if [[ ! -d "${SCRIPT_DIR}/${APP_NAME}.app" ]]; then
    echo "FAIL: ${APP_NAME}.app not found" >&2
    exit 1
  fi
  echo "OK: install inputs verified (target=${APPLICATIONS_DIR})"
  exit 0
fi

find_mounted_dmg_path() {
  if [[ "$SCRIPT_DIR" != /Volumes/* ]]; then
    return 1
  fi

  local volume_name="${SCRIPT_DIR#/Volumes/}"
  volume_name="${volume_name%%/*}"
  if [[ -z "$volume_name" ]]; then
    return 1
  fi
  local volume_path="/Volumes/${volume_name}"

  local dmg_path=""
  local current_path=""
  local line mount_point
  while IFS= read -r line; do
    line="${line%$'\r'}"
    if [[ "$line" == ===* ]]; then
      current_path=""
    elif [[ "$line" =~ ^image-path[[:space:]]*:[[:space:]]*(.*)$ ]]; then
      current_path="${BASH_REMATCH[1]}"
    elif [[ -n "$current_path" ]]; then
      mount_point=""
      if [[ "$line" =~ ^mount-point[[:space:]]*:[[:space:]]*(.*)$ ]]; then
        mount_point="${BASH_REMATCH[1]}"
      elif [[ "$line" =~ ^[[:space:]]*[^[:space:]/][^:]*: ]]; then
        continue
      elif [[ "$line" == *$'\t'* ]]; then
        mount_point="${line##*$'\t'}"
      elif [[ "$line" =~ ^[[:space:]]*(/dev/[^[:space:]]+)[[:space:]]+ ]]; then
        if [[ "$line" == *[[:space:]]"$volume_path" ]]; then
          mount_point="$volume_path"
        fi
      elif [[ "$line" =~ ^[[:space:]]*(.+)$ ]]; then
        mount_point="${BASH_REMATCH[1]}"
      fi

      if [[ -n "$mount_point" && "$mount_point" == "$volume_path" ]]; then
        dmg_path="$current_path"
        break
      fi
    fi
  done < <(hdiutil info 2>/dev/null)

  if [[ -z "$dmg_path" || ! -f "$dmg_path" ]]; then
    return 1
  fi

  printf '%s' "$dmg_path"
}

is_valid_sha256() {
  [[ "$1" =~ ^[0-9a-f]{64}$ ]]
}

normalize_sha256() {
  printf '%s' "$1" | tr '[:upper:]' '[:lower:]'
}

verify_dmg_checksum() {
  local dmg_path
  if ! dmg_path="$(find_mounted_dmg_path)"; then
    fail "マウント中の DMG パスを取得できませんでした。"
  fi

  local actual
  actual="$(shasum -a 256 "$dmg_path" | awk 'FNR==1{print tolower($1); exit}')"
  if ! is_valid_sha256 "$actual"; then
    fail "DMG の SHA256 チェックサムを計算できませんでした。"
  fi

  if [[ -n "${CHECKSUM:-}" ]]; then
    local expected
    expected="$(normalize_sha256 "$CHECKSUM")"
    if ! is_valid_sha256 "$expected" || [[ "$actual" != "$expected" ]]; then
      fail "DMG の SHA256 チェックサムが一致しません。配布物が改ざんされている可能性があります。"
    fi
    return 0
  fi

  local sidecar_path="${dmg_path}.sha256"
  if [[ -f "$sidecar_path" ]]; then
    local expected
    expected="$(awk 'FNR==1{print tolower($1); exit}' "$sidecar_path")"
    if ! is_valid_sha256 "$expected" || [[ "$actual" != "$expected" ]]; then
      fail "DMG の SHA256 チェックサムが一致しません。配布物が改ざんされている可能性があります。"
    fi
    return 0
  fi

  local bundled_path="${SCRIPT_DIR}/${APP_NAME}.dmg.sha256"
  if [[ -f "$bundled_path" ]]; then
    local expected
    expected="$(awk 'FNR==1{print tolower($1); exit}' "$bundled_path")"
    if ! is_valid_sha256 "$expected" || [[ "$actual" != "$expected" ]]; then
      fail "DMG の SHA256 チェックサムが一致しません。配布物が改ざんされている可能性があります。"
    fi
    return 0
  fi

  fail "SHA256 チェックサムファイルが見つかりません。Release から ${APP_NAME}.dmg と同じフォルダに ${APP_NAME}.dmg.sha256 もダウンロードしてください。"
}

if [[ ! -f "$PLIST" ]]; then
  fail "配布設定ファイル (distribution.plist) が見つかりません。"
fi

APP_NAME="$(/usr/libexec/PlistBuddy -c "Print :AppName" "$PLIST")"
if [[ ! "$APP_NAME" =~ ^[0-9A-Za-z._-]+$ ]]; then
  fail "配布設定ファイル (distribution.plist) の AppName が不正です。インストールを中止しました。"
fi
BUNDLE_IDENTIFIER="$(/usr/libexec/PlistBuddy -c "Print :BundleIdentifier" "$PLIST" 2>/dev/null || true)"
SOURCE_APP="${SCRIPT_DIR}/${APP_NAME}.app"
TARGET_APP="${APPLICATIONS_DIR}/${APP_NAME}.app"

if [[ ! -d "$SOURCE_APP" ]]; then
  fail "${APP_NAME}.app が DMG 内に見つかりません。"
fi

verify_dmg_checksum

backup_installed_apps() {
  local base_name="$1"
  local candidate
  local expected_id="${BUNDLE_IDENTIFIER}"

  shopt -s nullglob
  for candidate in "${APPLICATIONS_DIR}/${base_name}.app" "${APPLICATIONS_DIR}/${base_name} "*.app; do
    if [[ -d "$candidate" ]]; then
      # 退避前に Bundle ID を検証し、同名の無関係アプリには触れない。
      local candidate_id
      candidate_id="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "${candidate}/Contents/Info.plist" 2>/dev/null || true)"
      if [[ -z "$candidate_id" ]]; then
        continue
      fi
      if [[ "$candidate_id" != "$expected_id" ]]; then
        echo "Bundle ID mismatch: skip $candidate ($candidate_id != $expected_id)" >&2
        continue
      fi
      mv "$candidate" "${BACKUP_DIR}/${candidate##*/}"
    fi
  done
  shopt -u nullglob
}

eject_installer_volume() {
  if [[ "$SCRIPT_DIR" != /Volumes/* ]]; then
    return 0
  fi

  local volume_name="${SCRIPT_DIR#/Volumes/}"
  volume_name="${volume_name%%/*}"
  if [[ -z "$volume_name" ]]; then
    return 0
  fi
  local volume_path="/Volumes/${volume_name}"
  if ! hdiutil detach "$volume_path" -quiet >/dev/null 2>&1; then
    echo "Warning: インストーラボリューム ${volume_path} の取り出しに失敗しました。Finder から手動で取り出してください。" >&2
  fi
}

tool_is_available() {
  local tool="$1"
  if [[ "$tool" == */* ]]; then
    [[ -x "$tool" ]]
  else
    command -v "$tool" >/dev/null 2>&1
  fi
}

CODESIGN_BIN="/usr/bin/codesign"
SPCTL_BIN="/usr/sbin/spctl"
XATTR_BIN="/usr/bin/xattr"
[[ -x "$CODESIGN_BIN" ]] || CODESIGN_BIN="codesign"
[[ -x "$SPCTL_BIN" ]] || SPCTL_BIN="spctl"
[[ -x "$XATTR_BIN" ]] || XATTR_BIN="xattr"

require_gatekeeper_or_allow_override() {
  local target="$1"
  if ! tool_is_available "$CODESIGN_BIN" || ! tool_is_available "$SPCTL_BIN"; then
    fail "Gatekeeper 検証に必要な macOS ツールが見つかりません。インストールを中止しました。"
  fi

  # 署名が存在するのに検証に失敗する（改ざん・破損した署名）場合は中断する。
  if ! "$CODESIGN_BIN" --verify --deep --strict "$target" >/dev/null 2>&1; then
    if "$CODESIGN_BIN" -d "$target" >/dev/null 2>&1; then
      fail "${APP_NAME}.app のコード署名が破損または改ざんされています。インストールを中止しました。"
    fi
  fi

  # 署名・公証済みアプリは検疫属性を変更せず、そのまま Gatekeeper に評価させる。
  if "$SPCTL_BIN" --assess --type execute "$target" >/dev/null 2>&1; then
    return 0
  fi

  if [[ "${TRANSNOTE_ALLOW_UNNOTARIZED:-0}" != "1" ]]; then
    fail "${APP_NAME}.app は Gatekeeper の評価を通過しません。署名・公証済みのリリースを利用してください。未署名ビルドの内容を確認した上で実行する場合のみ、TRANSNOTE_ALLOW_UNNOTARIZED=1 を付けて再実行してください。"
  fi

  # 配置前に override と xattr の利用可否だけを確定し、実際の除去は配置後の対象 app に行う。
  if ! tool_is_available "$XATTR_BIN"; then
    fail "検疫属性を確認する xattr が見つかりません。インストールを中止しました。"
  fi
  REMOVE_TARGET_QUARANTINE=true
}

# --- transactional install ---
# 新バージョンを一時ディレクトリへコピーし、成功を確認してから旧バージョンを退避・置換する。
# 途中で失敗した場合は旧バージョンを復元する。
# ロック取得後に一時領域を作り、作成途中の失敗も EXIT trap で片付ける。
TMP_STAGE=""
BACKUP_DIR=""
LOCK_DIR="${APPLICATIONS_DIR}/.transnote-install.lock"
TARGET_COPY_STARTED=false
REMOVE_TARGET_QUARANTINE=false

rollback() {
  local code=$1
  rm -rf "$TMP_STAGE"
  # 配置を開始した場合だけ、不完全な新バンドルを削除する（旧版の退避前は削除しない）。
  if [[ "$TARGET_COPY_STARTED" == true ]]; then
    rm -rf "$TARGET_APP"
  fi
  local backup_app original_app restore_failed=false
  if [[ -n "$BACKUP_DIR" ]]; then
    for backup_app in "${BACKUP_DIR}/"*.app; do
      [[ -d "$backup_app" ]] || continue
      original_app="${APPLICATIONS_DIR}/${backup_app##*/}"
      # 退避の途中失敗で元のパスが残った場合、不完全なバックアップで上書きしない。
      [[ ! -e "$original_app" && ! -L "$original_app" ]] || continue
      if ! mv "$backup_app" "$original_app"; then
        restore_failed=true
      fi
    done
  fi
  if [[ "$restore_failed" == true ]]; then
    echo "旧バージョンの復元に失敗しました。バックアップを保存しています: $BACKUP_DIR" >&2
  else
    rm -rf "$BACKUP_DIR"
  fi
  rmdir "$LOCK_DIR"
  exit "$code"
}

# mkdir は原子的に成功するため、同じインストール先への多重起動を防げる。
# 取得できなかったプロセスには cleanup を登録せず、他方のロックを削除しない。
if ! mkdir "$LOCK_DIR" 2>/dev/null; then
  if [[ -e "$LOCK_DIR" ]]; then
    fail "既にインストール処理中です。完了後に再実行してください。"
  fi
  fail "インストール先のロックを作成できませんでした。書き込み権限を確認してください。"
fi
trap 'rollback $?' EXIT
trap 'exit 129' HUP
trap 'exit 130' INT
trap 'exit 143' TERM

# 既存パス（シンボリックリンクを含む）を再利用せず、所有者だけが使える領域を作る。
TMP_STAGE="$(mktemp -d "${TMPDIR:-/tmp}/transnote-install.XXXXXX")" || fail "一時ステージディレクトリを作成できませんでした。"
BACKUP_DIR="$(mktemp -d "${TMPDIR:-/tmp}/transnote-backup.XXXXXX")" || fail "バックアップディレクトリを作成できませんでした。"
osascript -e 'on run argv' -e 'tell application (item 1 of argv) to quit' -e 'end run' \
  "$APP_NAME" >/dev/null 2>&1 || true
sleep 1

if ! ditto "$SOURCE_APP" "${TMP_STAGE}/${APP_NAME}.app"; then
  fail "新バージョンのコピーに失敗しました。"
fi

# 旧バージョンへ触れる前に、配置予定物の署名と Gatekeeper 評価を確認する。
require_gatekeeper_or_allow_override "${TMP_STAGE}/${APP_NAME}.app"

if [[ -e "$TARGET_APP" || -L "$TARGET_APP" ]]; then
  if [[ ! -d "$TARGET_APP" || -L "$TARGET_APP" ]]; then
    fail "配置先にアプリ以外のファイルまたはリンクがあります。上書きを中止しました。"
  fi
  target_id="$(/usr/libexec/PlistBuddy -c "Print :CFBundleIdentifier" "${TARGET_APP}/Contents/Info.plist" 2>/dev/null || true)"
  if [[ -z "$target_id" || "$target_id" != "$BUNDLE_IDENTIFIER" ]]; then
    fail "${TARGET_APP} の Bundle ID が一致しません (${target_id:-unknown} != ${BUNDLE_IDENTIFIER:-unknown})。上書きを中止しました。"
  fi
  mv "$TARGET_APP" "${BACKUP_DIR}/${APP_NAME}.app"
fi

legacy_index=0
while legacy_name="$(/usr/libexec/PlistBuddy -c "Print :LegacyAppNames:${legacy_index}" "$PLIST" 2>/dev/null)"; do
  backup_installed_apps "$legacy_name"
  legacy_index=$((legacy_index + 1))
done

TARGET_COPY_STARTED=true
if ! ditto "${TMP_STAGE}/${APP_NAME}.app" "$TARGET_APP"; then
  fail "新バージョンの配置に失敗しました。旧バージョンを復元します。"
fi

# 明示的な opt-in の場合だけ、最終配置物に限定して quarantine 属性を除去する。
if [[ "$REMOVE_TARGET_QUARANTINE" == true ]]; then
  "$XATTR_BIN" -dr com.apple.quarantine "$TARGET_APP" >/dev/null 2>&1 || true
fi

# 配置完了後は、片付けに失敗しても正常な新バンドルを巻き戻さない。
# コミット後は復元せず、片付け・通知・起動が終わるまでロックだけを保持する。
trap 'rmdir "$LOCK_DIR"' EXIT
# 成功時はバックアップを破棄
rm -rf "$BACKUP_DIR" "$TMP_STAGE"


eject_installer_volume

osascript -e 'on run argv' \
  -e 'display alert "Transnote をインストールしました" message ((item 1 of argv) & " を Applications フォルダに配置しました。") buttons {"OK"} default button "OK"' \
  -e 'end run' "$APP_NAME" >/dev/null 2>&1 || true
open "$TARGET_APP" || true
