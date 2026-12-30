#!/usr/bin/env bash
# Source from release.yml and create-dmg.sh so both describe the same build state.
# SIGNED and NOTARIZED are set by the release workflow after successful signing.
# security_notice and signature_note are outputs read by the sourcing callers.
# trust_scope_note is shared by the release notes and the DMG readme.
# shellcheck disable=SC2034
trust_scope_note="※ この案内は **${APP_NAME} について**のものです。他のアプリで同様の警告が出たときは、そのアプリの配布元が信頼できるか必ず確認してください。"

# shellcheck disable=SC2034
if [[ "${NOTARIZED:-0}" == "1" ]]; then
  security_notice="Developer ID で署名・公証済みのビルドです。"
  signature_note="このビルドは Developer ID で署名・公証済みです。"
elif [[ "${SIGNED:-0}" == "1" ]]; then
  security_notice="Developer ID で署名済みのビルドです。公証は行われていません。"
  signature_note="このビルドは Developer ID で署名済みです。公証には App Store Connect API key 等の secrets 設定が必要です。"
else
  security_notice="**Developer ID 署名・Apple 公証なしのビルドです。** macOS が ${APP_NAME} の開発元を確認できず、起動をブロックする場合があります。ダウンロード元とチェックサムを確認してください。macOS がマルウェアを検出したと明示した場合は起動しないでください。"
  signature_note="Developer ID 署名・Apple 公証は行っていません。GitHub Releases の SHA256 チェックサムと GitHub のビルド証明で、配布物の整合性と出所を確認できます。"
fi
