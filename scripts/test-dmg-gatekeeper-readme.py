#!/usr/bin/env python3
"""署名案内の共有と Release 本文の状態別表示を実際のシェルで検証する。"""
import os
from pathlib import Path
import plistlib
import re
import shlex
import shutil
import subprocess
import tempfile
import textwrap
import unittest

ROOT = Path(__file__).resolve().parent.parent


class GatekeeperReadmeTests(unittest.TestCase):
    def test_method_c_describes_both_permission_targets(self):
        readme = (ROOT / "Config/dmg-gatekeeper-readme.txt").read_text(encoding="utf-8")
        method_c = readme.split("【方法 C】システム設定から許可\n", 1)[1].split("\n■", 1)[0]
        step = re.search(r"^3\..*(?:\n[ \t]+.*)*", method_c, re.MULTILINE)
        self.assertIsNotNone(step, "方法 C の許可対象を説明する手順3がありません")
        for target in ("@INSTALL_SCRIPT_NAME@", "@APP_NAME@", "このまま開く"):
            self.assertIn(target, step.group())

    def test_release_rejects_app_name_with_shell_metacharacters(self):
        workflow = (ROOT / ".github/workflows/release.yml").read_text()
        step = workflow.split("      - name: Read distribution config\n", 1)[1]
        step = step.split("\n      - name:", 1)[0]
        script = textwrap.dedent(step.split("        run: |\n", 1)[1])
        self.assertIn("source ./scripts/distribution-config.sh", script)
        self.assertIn('app_name="$(read_app_name Config/distribution.plist)"', script)
        validation_script = (
            f"source {shlex.quote(str(ROOT / 'scripts/distribution-config.sh'))}\n"
            'validate_app_name "$TEST_APP_NAME" Config/distribution.plist\n'
        )

        for app_name in ("Transnote", "Transnote-1.2.3", "Transnote_v2"):
            with self.subTest(app_name=app_name), tempfile.TemporaryDirectory() as work:
                result = subprocess.run(
                    ["bash", "-c", validation_script],
                    cwd=work,
                    env={**os.environ, "TEST_APP_NAME": app_name},
                    capture_output=True,
                    text=True,
                )
                self.assertEqual(result.returncode, 0, result.stderr)

        for app_name in ("Transnote;id", "$(id)", "`id`", "Transnote\n1"):
            with self.subTest(app_name=app_name), tempfile.TemporaryDirectory() as work:
                result = subprocess.run(
                    ["bash", "-c", validation_script],
                    cwd=work,
                    env={**os.environ, "TEST_APP_NAME": app_name},
                    capture_output=True,
                    text=True,
                )
                self.assertNotEqual(result.returncode, 0, "シェルメタ文字を含む AppName は拒否すること")


    def test_release_checksum_step_receives_paths_through_env(self):
        workflow = (ROOT / ".github/workflows/release.yml").read_text()
        step = workflow.split("      - name: Compute SHA256 checksums\n", 1)[1]
        step = step.split("\n      - name:", 1)[0]
        script = textwrap.dedent(step.split("        run: |\n", 1)[1])
        self.assertNotIn("${{", script, "run スクリプトへ式を直接埋め込まないこと")
        self.assertIn('versioned_dmg="$VERSIONED_DMG"', script)
        self.assertIn('latest_dmg="$LATEST_DMG"', script)

    def test_readme_uses_distribution_placeholders_instead_of_hardcoded_names(self):
        readme = (ROOT / "Config/dmg-gatekeeper-readme.txt").read_text(encoding="utf-8")
        for placeholder in ("@APP_NAME@", "@DMG_NAME@", "@INSTALL_SCRIPT_NAME@", "@LEGACY_APP_NAMES@", "@TRUST_SCOPE_NOTE@"):
            self.assertIn(placeholder, readme)
        for hardcoded in ("Transnote", "インストール.command", "LocalTranscriber.app"):
            self.assertNotIn(hardcoded, readme, f"案内文に {hardcoded} が直接書かれています")

    def test_create_dmg_replaces_readme_placeholders_from_distribution_config(self):
        script = (ROOT / "scripts/create-dmg.sh").read_text(encoding="utf-8")
        for placeholder in ("@APP_NAME@", "@DMG_NAME@", "@INSTALL_SCRIPT_NAME@", "@LEGACY_APP_NAMES@", "@TRUST_SCOPE_NOTE@"):
            self.assertIn(placeholder, script)
        self.assertIn("replace_readme_placeholders", script)
        self.assertIn("Print :LegacyAppNames:", script)

    def test_readme_keeps_build_specific_notice_in_one_placeholder(self):
        readme = (ROOT / "Config/dmg-gatekeeper-readme.txt").read_text(encoding="utf-8")
        self.assertEqual(readme.count("@SECURITY_NOTICE@"), 1)
        self.assertEqual(readme.count("@TRUST_SCOPE_NOTE@"), 1)
        for stale_claim in ("未署名", "署名がないため", "署名）をおこなわず", "署名済み"):
            self.assertNotIn(stale_claim, readme)

    def test_release_body_uses_shared_notice_for_each_signing_state(self):
        workflow = (ROOT / ".github/workflows/release.yml").read_text()
        step = workflow.split("      - name: Prepare release notes\n", 1)[1]
        step = step.split("\n      - name:", 1)[0]
        script = textwrap.dedent(step.split("        run: |\n", 1)[1])
        # GitHub 式は env: で渡す。run スクリプトへ直接補間しないことを確認する。
        self.assertNotIn("${{", script, "run スクリプトへ式を直接埋め込まないこと")
        self.assertIn("source ./scripts/release-security-notice.sh", script)
        self.assertIn("$trust_scope_note", script)
        step_header = step.split("        run: |\n", 1)[0]
        step_env = set(
            re.findall(r"(?m)^          ([A-Z0-9_]+): \$\{\{ [^}]+ \}\}$", step_header)
        )
        self.assertEqual(
            step_env,
            {"VERSIONED_DMG_NAME", "LATEST_DMG_NAME", "VERSIONED_HASH", "LATEST_HASH"},
        )
        env_values = {
            "VERSIONED_DMG_NAME": "Transnote-1.2.3.dmg",
            "LATEST_DMG_NAME": "Transnote.dmg",
            "VERSIONED_HASH": "a" * 64,
            "LATEST_HASH": "a" * 64,
        }

        unsigned_notice = "Developer ID 署名・Apple 公証なしのビルドです。"
        unsigned_note = "Developer ID 署名・Apple 公証は行っていません。"
        signed_notice = "Developer ID で署名済みのビルドです。公証は行われていません。"
        notarized_notice = "Developer ID で署名・公証済みのビルドです。"
        for flags, notice, signature in (
            ({}, unsigned_notice, unsigned_note),
            ({"SIGNED": "0", "NOTARIZED": "0"}, unsigned_notice, unsigned_note),
            ({"SIGNED": "1"}, signed_notice, "公証には App Store Connect API key 等の secrets 設定が必要です。"),
            ({"SIGNED": "1", "NOTARIZED": "1"}, notarized_notice, "このビルドは Developer ID で署名・公証済みです。"),
            ({"NOTARIZED": "1"}, notarized_notice, "このビルドは Developer ID で署名・公証済みです。"),
        ):
            with self.subTest(flags=flags), tempfile.TemporaryDirectory(prefix="release notes ") as work:
                work = Path(work)
                (work / "scripts").mkdir()
                shutil.copy(ROOT / "scripts/release-security-notice.sh", work / "scripts")
                env = dict(os.environ)
                env.pop("SIGNED", None)
                env.pop("NOTARIZED", None)
                env.update(
                    APP_NAME="Transnote",
                    INSTALL_SCRIPT_NAME="インストール.command",
                    EXPECTED_REPOSITORY="T3pp31/Transnote",
                )
                env.update(env_values)
                env.update(flags)
                result = subprocess.run(
                    ["bash", "-c", script], cwd=work, env=env, capture_output=True, text=True
                )
                self.assertEqual(result.returncode, 0, result.stderr)
                body = (work / "release_body.md").read_text()
                self.assertIn(notice, body.splitlines()[0])
                self.assertIn(signature, body.splitlines()[-1])
                self.assertIn("そのアプリの配布元が信頼できるか必ず確認してください", body)
                self.assertIn("Transnote.dmg.sha256", body)
                self.assertIn("shasum -a 256 -c Transnote-1.2.3.dmg.sha256", body)
                if flags.get("SIGNED") == "1" or flags.get("NOTARIZED") == "1":
                    self.assertNotIn(unsigned_notice, body)


if __name__ == "__main__":
    unittest.main()
