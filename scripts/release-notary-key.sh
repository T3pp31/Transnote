#!/usr/bin/env bash
# notarytool の App Store Connect API key を安全な一時ファイルへ書き出す共通ヘルパー。
# source して write_notary_key / cleanup_notary_key を呼び出す。

write_notary_key() {
  local key_path="$1"
  if [[ -z "$key_path" ]]; then
    echo "write_notary_key requires key_path" >&2
    return 1
  fi
  if [[ -z "${APPLE_API_KEY:-}" ]]; then
    echo "APPLE_API_KEY must be set" >&2
    return 1
  fi

  # printf はシェル組み込みなので、鍵本文はプロセス引数に現れない。
  (umask 077; printf '%s\n' "$APPLE_API_KEY" > "$key_path")
}

cleanup_notary_key() {
  local key_path="$1"
  rm -f "$key_path"
}
