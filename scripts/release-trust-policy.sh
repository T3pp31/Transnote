#!/usr/bin/env bash
# リリース署名・公証ポリシーの fail-closed 判定。source して各関数を呼び出す。

unsigned_release_is_allowed() {
  [[ "${ALLOW_UNSIGNED_RELEASE:-false}" == "true" ]]
}

require_release_trust_secrets() {
  if unsigned_release_is_allowed; then
    echo "WARNING: unsigned/unnotarized release explicitly allowed by workflow input." >&2
    return 0
  fi

  local missing=()
  if [[ "${HAS_SIGNING_SECRETS:-false}" != "true" ]]; then
    missing+=("Developer ID signing secrets")
  fi
  if [[ "${HAS_NOTARIZATION_SECRETS:-false}" != "true" ]]; then
    missing+=("notarization secrets")
  fi
  if (( ${#missing[@]} > 0 )); then
    printf 'Refusing to release without required trust configuration: %s\n' "${missing[*]}" >&2
    echo 'Configure the secrets, or rerun workflow_dispatch with allow_unsigned_release=true only if an unsigned release is intentional.' >&2
    return 1
  fi
}

verify_release_trust_state() {
  local versioned_dmg="$1"

  if unsigned_release_is_allowed; then
    echo "WARNING: continuing because an unsigned/unnotarized release was explicitly allowed." >&2
    return 0
  fi
  if [[ "${SIGNED:-0}" != "1" || "${NOTARIZED:-0}" != "1" ]]; then
    echo "Refusing to publish: signed or notarized state is missing (SIGNED=${SIGNED:-0}, NOTARIZED=${NOTARIZED:-0})." >&2
    return 1
  fi
  if [[ -z "$versioned_dmg" || ! -f "$versioned_dmg" ]]; then
    echo "Refusing to publish: signed DMG is missing." >&2
    return 1
  fi

  # 状態フラグだけでなく、公開対象の DMG 自体を検証する。
  /usr/bin/codesign --verify --verbose=2 "$versioned_dmg" || return
  /usr/bin/xcrun stapler validate "$versioned_dmg"
}
