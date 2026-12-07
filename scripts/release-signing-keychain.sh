#!/usr/bin/env bash
# リリース署名（App / DMG）で共通利用する一時キーチェーンの構築・破棄ヘルパー。
# source して setup_signing_keychain / cleanup_signing_keychain を呼び出す。

# security -i の 1 行あたりの上限（Apple security ツールの MAX_LINE_LEN）。
SIGNING_KEYCHAIN_MAX_LINE_LEN=4096

cleanup_signing_keychain() {
  local keychain_path="$1"
  local cert_path="$2"
  security delete-keychain "$keychain_path" || true
  rm -f "$cert_path"
}

# パスワード等の秘密情報を argv に載せないよう、security -i の標準入力へ
# 1 コマンドずつ渡す。1 回の起動で 1 コマンドのみ実行し、終了コードを伝播させる。
_run_security_via_stdin() {
  local line="" arg quoted
  for arg in "$@"; do
    if [[ "$arg" == *$'\n'* || "$arg" == *$'\r'* ]]; then
      echo "security arguments must not contain newline characters" >&2
      return 1
    fi
    quoted="${arg//\\/\\\\}"
    quoted="${quoted//\"/\\\"}"
    line+="${line:+ }\"${quoted}\""
  done
  if (( ${#line} >= SIGNING_KEYCHAIN_MAX_LINE_LEN )); then
    echo "security command line is too long for interactive mode" >&2
    return 1
  fi
  printf '%s\n' "$line" | security -i
}

setup_signing_keychain() {
  local keychain_path="$1"
  local cert_path="$2"
  local keychain_password

  if [[ -z "$keychain_path" || -z "$cert_path" ]]; then
    echo "setup_signing_keychain requires keychain_path and cert_path" >&2
    return 1
  fi
  if [[ -z "${CERTIFICATE_BASE64:-}" || -z "${CERTIFICATE_PASSWORD:-}" ]]; then
    echo "CERTIFICATE_BASE64 and CERTIFICATE_PASSWORD must be set" >&2
    return 1
  fi

  # 一時キーチェーンのパスワードは証明書パスワードと分離し、毎回ランダムに生成する。
  keychain_password="$(od -An -N32 -tx1 /dev/urandom | tr -d ' \n')"
  if [[ ${#keychain_password} -ne 64 ]]; then
    echo "failed to generate temporary keychain password" >&2
    return 1
  fi

  _run_security_via_stdin create-keychain -p "$keychain_password" "$keychain_path" || return
  security set-keychain-settings -lut 21600 "$keychain_path" || return
  _run_security_via_stdin unlock-keychain -p "$keychain_password" "$keychain_path" || return
  (umask 077 && printf '%s' "$CERTIFICATE_BASE64" | base64 --decode > "$cert_path") || return
  _run_security_via_stdin import "$cert_path" -k "$keychain_path" \
    -P "$CERTIFICATE_PASSWORD" -T /usr/bin/codesign || return
  _run_security_via_stdin set-key-partition-list -S apple-tool:,apple:,codesign: \
    -s -k "$keychain_password" "$keychain_path" || return
  security list-keychain -d user -s "$keychain_path"
}
