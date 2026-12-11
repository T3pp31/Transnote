#!/usr/bin/env bash
# Shared validation for Config/distribution.plist values used by release tooling.

validate_app_name() {
  local app_name="$1"
  local distribution_plist="$2"
  if [[ -z "$app_name" || "$app_name" == *$'\n'* || "$app_name" == *$'\r'* ]]; then
    echo "AppName must be a non-empty single-line value: $distribution_plist" >&2
    return 1
  fi
  # AppName はパス・DMG 名・Release 本文へ展開されるため、シェルメタ文字を拒否する。
  if ! [[ "$app_name" =~ ^[0-9A-Za-z._-]+$ ]]; then
    echo "AppName must contain only alphanumerics, '.', '_' or '-': $distribution_plist" >&2
    return 1
  fi
}

read_app_name() {
  local distribution_plist="$1"
  local app_name
  if [[ -x /usr/libexec/PlistBuddy ]]; then
    if ! app_name="$(/usr/libexec/PlistBuddy -c 'Print :AppName' "$distribution_plist")"; then
      echo "AppName could not be read: $distribution_plist" >&2
      return 1
    fi
  else
    if ! app_name="$(python3 -c '
import plistlib, sys
with open(sys.argv[1], "rb") as stream:
    print(plistlib.load(stream)["AppName"])
' "$distribution_plist")"; then
      echo "AppName could not be read: $distribution_plist" >&2
      return 1
    fi
  fi
  validate_app_name "$app_name" "$distribution_plist" || return 1
  printf '%s' "$app_name"
}
