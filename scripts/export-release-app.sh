#!/usr/bin/env bash
# Extract the configured app from an Xcode archive for distribution.
set -euo pipefail

ROOT_DIR="$(cd "$(dirname "${BASH_SOURCE[0]}")/.." && pwd)"
DISTRIBUTION_PLIST="${ROOT_DIR}/Config/distribution.plist"
ENTITLEMENTS_PATH="${ROOT_DIR}/LocalTranscriber/LocalTranscriber.entitlements"

usage() {
  cat <<EOF
Usage: $(basename "$0") --archive <path.xcarchive> --output <dir> [options]

Options:
  --archive PATH     Path to the .xcarchive produced by xcodebuild archive
  --output PATH      Directory where the configured .app will be copied
  --sign IDENTITY    Developer ID signing identity (optional)
  --ad-hoc-sign      Apply and verify a local ad-hoc signature (no Developer ID or notarization)
  --team TEAM_ID     Validate signing Team ID (requires --sign unless --verify-only)
  --verify-only      Verify signature on an existing app in --output (fails if unsigned)
  --allow-unsigned   Allow unsigned apps with --verify-only (incompatible with --sign/--team)
  -h, --help         Show this help
EOF
}

ARCHIVE_PATH=""
OUTPUT_DIR=""
SIGN_IDENTITY=""
TEAM_ID=""
VERIFY_ONLY=0
ALLOW_UNSIGNED=0
SIGN_SPECIFIED=0
TEAM_SPECIFIED=0
AD_HOC_SIGN=0

while [[ $# -gt 0 ]]; do
  case "$1" in
    --archive)
      if [[ $# -lt 2 ]]; then
        echo "Missing value for --archive" >&2
        usage >&2
        exit 1
      fi
      ARCHIVE_PATH="$2"
      shift 2
      ;;
    --output)
      if [[ $# -lt 2 ]]; then
        echo "Missing value for --output" >&2
        usage >&2
        exit 1
      fi
      OUTPUT_DIR="$2"
      shift 2
      ;;
    --sign)
      if [[ $# -lt 2 ]]; then
        echo "Missing value for --sign" >&2
        usage >&2
        exit 1
      fi
      SIGN_SPECIFIED=1
      SIGN_IDENTITY="$2"
      shift 2
      ;;
    --ad-hoc-sign)
      AD_HOC_SIGN=1
      shift
      ;;
    --team)
      if [[ $# -lt 2 ]]; then
        echo "Missing value for --team" >&2
        usage >&2
        exit 1
      fi
      TEAM_SPECIFIED=1
      TEAM_ID="$2"
      shift 2
      ;;
    --verify-only)
      VERIFY_ONLY=1
      shift
      ;;
    --allow-unsigned)
      ALLOW_UNSIGNED=1
      shift
      ;;
    -h|--help)
      usage
      exit 0
      ;;
    *)
      echo "Unknown argument: $1" >&2
      usage >&2
      exit 1
      ;;
  esac
done

if [[ -z "$OUTPUT_DIR" ]]; then
  echo "Missing required option: --output" >&2
  usage >&2
  exit 1
fi

if [[ "$AD_HOC_SIGN" -eq 1 && ( "$SIGN_SPECIFIED" -eq 1 || "$TEAM_SPECIFIED" -eq 1 || "$VERIFY_ONLY" -eq 1 || "$ALLOW_UNSIGNED" -eq 1 ) ]]; then
  echo "--ad-hoc-sign is only for export and cannot be combined with --sign, --team, --verify-only or --allow-unsigned" >&2
  exit 1
fi

if [[ "$SIGN_SPECIFIED" -eq 1 && -z "$SIGN_IDENTITY" ]]; then
  echo "--sign requires a non-empty signing identity" >&2
  exit 1
fi

if [[ "$ALLOW_UNSIGNED" -eq 1 && ( -n "$SIGN_IDENTITY" || "$TEAM_SPECIFIED" -eq 1 ) ]]; then
  echo "--allow-unsigned cannot be combined with --sign or --team" >&2
  exit 1
fi

if [[ "$TEAM_SPECIFIED" -eq 1 ]]; then
  if [[ "$VERIFY_ONLY" -eq 0 && -z "$SIGN_IDENTITY" ]]; then
    echo "--team requires --sign with a signing identity" >&2
    exit 1
  fi
  if [[ ! "$TEAM_ID" =~ ^[A-Z0-9]{10}$ ]]; then
    echo "Invalid --team value: expected a 10-character Apple Team ID" >&2
    exit 1
  fi
fi

source "${ROOT_DIR}/scripts/distribution-config.sh"
APP_NAME="$(read_app_name "$DISTRIBUTION_PLIST")"

APP_PATH="${OUTPUT_DIR}/${APP_NAME}.app"

path_is_within() {
  local child="$1"
  local parent="$2"
  if [[ "$parent" == "/" ]]; then
    [[ "$child" == /* ]]
  else
    [[ "$child" == "$parent"/* ]]
  fi
}

# 出力先は lexical path ではなく symlink 解決後の親ディレクトリ基準で扱う。
# 既存の出力 app が symlink の場合、実体が --output 内にあることだけを確認し、
# copy 経路では rm -rf が symlink 自体を外せるよう lexical path を保持する。
resolve_output_app_path() {
  if [[ "$VERIFY_ONLY" -eq 0 ]]; then
    mkdir -p "$OUTPUT_DIR"
  fi
  if [[ ! -d "$OUTPUT_DIR" ]]; then
    return 0
  fi

  resolved_output_dir="$(cd "$OUTPUT_DIR" && pwd -P)"
  resolved_output_path="${resolved_output_dir}/$(basename "$APP_PATH")"
  APP_PATH="$resolved_output_path"

  if [[ -L "$APP_PATH" && -d "$APP_PATH" ]]; then
    resolved_existing_app_path="$(cd "$APP_PATH" && pwd -P)"
    if ! path_is_within "$resolved_existing_app_path" "$resolved_output_dir"; then
      echo "Export path must stay inside --output: $APP_PATH" >&2
      exit 1
    fi
    if [[ "$VERIFY_ONLY" -eq 1 ]]; then
      APP_PATH="$resolved_existing_app_path"
    fi
  fi
}

resolve_expected_authority() {
  local identities line fingerprint certificate_name
  local normalized_fingerprint
  local identity_line_re='^[[:space:]]*[0-9]+\)[[:space:]]+([[:xdigit:]]{40})[[:space:]]+"([^"]+)"'

  if [[ ! "$SIGN_IDENTITY" =~ ^[[:xdigit:]]{40}$ ]]; then
    printf '%s' "$SIGN_IDENTITY"
    return 0
  fi

  if ! identities="$(security find-identity -v -p codesigning)"; then
    echo "Could not list valid codesigning identities to resolve signing fingerprint" >&2
    return 1
  fi

  normalized_fingerprint="$(printf '%s' "$SIGN_IDENTITY" | tr '[:lower:]' '[:upper:]')"
  while IFS= read -r line; do
    if [[ "$line" =~ $identity_line_re ]]; then
      fingerprint="$(printf '%s' "${BASH_REMATCH[1]}" | tr '[:lower:]' '[:upper:]')"
      certificate_name="${BASH_REMATCH[2]}"
      if [[ "$normalized_fingerprint" == "$fingerprint" ]]; then
        printf '%s' "$certificate_name"
        return 0
      fi
    fi
  done <<< "$identities"

  echo "Signing identity '${SIGN_IDENTITY}' was not found among valid codesigning identities" >&2
  return 1
}

verify_app_signature_metadata() {
  local details line actual_authority="" actual_team="" expected_authority=""

  if [[ -z "$SIGN_IDENTITY" && -z "$TEAM_ID" ]]; then
    return 0
  fi

  if ! details="$(codesign -d --verbose=4 "$APP_PATH" 2>&1)"; then
    echo "Could not inspect signature metadata for ${APP_PATH}" >&2
    return 1
  fi

  while IFS= read -r line; do
    if [[ -z "$actual_authority" && "$line" == Authority=* ]]; then
      actual_authority="${line#Authority=}"
    elif [[ -z "$actual_team" && "$line" == TeamIdentifier=* ]]; then
      actual_team="${line#TeamIdentifier=}"
    fi
  done <<< "$details"

  if [[ -n "$TEAM_ID" && "$actual_team" != "$TEAM_ID" ]]; then
    echo "App signature Team ID '${actual_team:-<none>}' does not match required Team ID '${TEAM_ID}'" >&2
    return 1
  fi

  if [[ -n "$SIGN_IDENTITY" ]]; then
    if ! expected_authority="$(resolve_expected_authority)"; then
      return 1
    fi
    if [[ "$actual_authority" != "$expected_authority" ]]; then
      echo "App signing authority '${actual_authority:-<none>}' does not match required identity '${expected_authority}'" >&2
      return 1
    fi
  fi
}

verify_app() {
  if [[ ! -d "$APP_PATH" ]]; then
    echo "App not found: $APP_PATH" >&2
    exit 1
  fi

  if ! codesign --verify --deep --strict "$APP_PATH" >/dev/null 2>&1; then
    if [[ -n "$SIGN_IDENTITY" || -n "$TEAM_ID" ]]; then
      echo "Signature verification failed for ${APP_PATH} (requested identity: ${SIGN_IDENTITY:-<any>}, team: ${TEAM_ID:-<any>})" >&2
      return 1
    fi
    if codesign -d "$APP_PATH" >/dev/null 2>&1; then
      echo "Invalid signature detected for ${APP_PATH}" >&2
      return 1
    fi
    if [[ "$VERIFY_ONLY" -eq 1 && "$ALLOW_UNSIGNED" -eq 0 ]]; then
      echo "App is unsigned: ${APP_PATH} (pass --allow-unsigned to permit unsigned apps)" >&2
      return 1
    fi
    echo "App is unsigned; skipping signature verification."
    return 0
  fi

  echo "Verifying signature for ${APP_PATH}"
  codesign --verify --deep --strict --verbose=2 "$APP_PATH"
  verify_app_signature_metadata
  spctl --assess --type execute --verbose=4 "$APP_PATH"
}

# A Team ID is only a constraint on a certificate, never a codesign --sign value.
# Look up both full certificate names and SHA-1 fingerprints to validate --team.
validate_signing_team() {
  local identities line fingerprint certificate_name matched=0
  local normalized_fingerprint=""
  local identity_line_re='^[[:space:]]*[0-9]+\)[[:space:]]+([[:xdigit:]]{40})[[:space:]]+"([^"]+)"'

  if ! identities="$(security find-identity -v -p codesigning)"; then
    echo "Could not list valid codesigning identities to validate --team" >&2
    return 1
  fi

  if [[ "$SIGN_IDENTITY" =~ ^[[:xdigit:]]{40}$ ]]; then
    normalized_fingerprint="$(printf '%s' "$SIGN_IDENTITY" | tr '[:lower:]' '[:upper:]')"
  fi

  while IFS= read -r line; do
    if [[ "$line" =~ $identity_line_re ]]; then
      fingerprint="$(printf '%s' "${BASH_REMATCH[1]}" | tr '[:lower:]' '[:upper:]')"
      certificate_name="${BASH_REMATCH[2]}"
      if [[ "$SIGN_IDENTITY" == "$certificate_name" || "$normalized_fingerprint" == "$fingerprint" ]]; then
        matched=1
        if [[ "$certificate_name" == *"(${TEAM_ID})" ]]; then
          return 0
        fi
      fi
    fi
  done <<< "$identities"

  if [[ "$matched" -eq 1 ]]; then
    echo "Signing identity '${SIGN_IDENTITY}' does not belong to Team ID ${TEAM_ID}" >&2
  else
    echo "Signing identity '${SIGN_IDENTITY}' was not found among valid codesigning identities" >&2
  fi
  return 1
}

resolve_output_app_path

if [[ "$VERIFY_ONLY" -eq 1 ]]; then
  verify_app
  exit 0
fi

if [[ -z "$ARCHIVE_PATH" ]]; then
  echo "Missing required option: --archive" >&2
  usage >&2
  exit 1
fi

if [[ ! -d "$ARCHIVE_PATH" ]]; then
  echo "Archive not found: $ARCHIVE_PATH" >&2
  exit 1
fi

SOURCE_APP="${ARCHIVE_PATH}/Products/Applications/${APP_NAME}.app"
if [[ ! -d "$SOURCE_APP" ]]; then
  echo "Application bundle not found in archive: $SOURCE_APP" >&2
  exit 1
fi

if [[ -n "$TEAM_ID" ]]; then
  validate_signing_team
fi

resolved_archive_path="$(cd "$ARCHIVE_PATH" && pwd -P)"
resolved_source_path="$(cd "$SOURCE_APP" && pwd -P)"
if ! path_is_within "$resolved_source_path" "$resolved_archive_path"; then
  echo "Source app must stay inside the archive: $SOURCE_APP" >&2
  exit 1
fi
if [[ "$resolved_output_path" == "$resolved_source_path" ]] ||
  path_is_within "$resolved_source_path" "$resolved_output_path" ||
  path_is_within "$resolved_output_path" "$resolved_source_path"; then
  echo "--output overlaps the source app inside the archive: $OUTPUT_DIR" >&2
  exit 1
fi

rm -rf "$APP_PATH"
ditto "$SOURCE_APP" "$APP_PATH"

if [[ "$AD_HOC_SIGN" -eq 1 ]]; then
  # An unsigned arm64 archive can contain a linker signature but no bundle seal.
  # Sign the exported bundle itself and verify its integrity, not publisher trust.
  codesign --force --sign - --entitlements "$ENTITLEMENTS_PATH" "$APP_PATH"
  codesign --verify --deep --strict --verbose=2 "$APP_PATH"
  echo "Exported ${APP_PATH}"
  exit 0
fi

if [[ -n "$SIGN_IDENTITY" ]]; then
  echo "Signing ${APP_PATH} with identity: ${SIGN_IDENTITY}"
  sign_args=(
    --force
    --deep
    --options runtime
    --timestamp
    --sign "$SIGN_IDENTITY"
    --entitlements "$ENTITLEMENTS_PATH"
  )
  if ! codesign "${sign_args[@]}" "$APP_PATH"; then
    echo "Failed to sign ${APP_PATH} with identity: ${SIGN_IDENTITY}" >&2
    exit 1
  fi
fi

verify_app
echo "Exported ${APP_PATH}"
