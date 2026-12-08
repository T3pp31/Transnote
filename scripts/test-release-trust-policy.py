#!/usr/bin/env python3
"""Release signing/notarization fail-closed policy regression tests."""

import os
from pathlib import Path
import re
import subprocess
import tempfile
import textwrap
import unittest

ROOT = Path(__file__).resolve().parent.parent
POLICY = (ROOT / "scripts/release-trust-policy.sh").read_text(encoding="utf-8")
# Linux 上のテストでは /usr/bin を差し替えられないため、実行ファイルだけ PATH 上の mock へ置き換える。
TEST_POLICY = POLICY.replace("/usr/bin/codesign", "codesign").replace("/usr/bin/xcrun", "xcrun")


class ReleaseTrustPolicyTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.workflow = (ROOT / ".github/workflows/release.yml").read_text(encoding="utf-8")

    def setUp(self):
        self.work = tempfile.TemporaryDirectory(prefix="release-trust-")
        self.addCleanup(self.work.cleanup)
        self.root = Path(self.work.name)
        self.bin = self.root / "bin"
        self.bin.mkdir()
        self.log = self.root / "events"
        self.dmg = self.root / "Transnote-1.0.0.dmg"
        self.dmg.write_bytes(b"signed dmg")
        self.log.write_text("")
        for name in ("codesign", "xcrun"):
            mock = self.bin / name
            mock.write_text(
                "#!/usr/bin/env bash\n"
                f"printf '{name} %s\\n' \"$*\" >> \"$MOCK_LOG\"\n"
                f"exit \"${{MOCK_{name.upper()}_STATUS:-0}}\"\n"
            )
            mock.chmod(0o755)

    def step_script(self, name):
        step = self.workflow.split(f"      - name: {name}\n", 1)[1]
        step = step.split("\n      - name:", 1)[0]
        return textwrap.dedent(step.split("        run: |\n", 1)[1])

    def run_policy(self, call, **values):
        env = dict(os.environ)
        controlled = (
            "ALLOW_UNSIGNED_RELEASE",
            "HAS_SIGNING_SECRETS",
            "HAS_NOTARIZATION_SECRETS",
            "SIGNED",
            "NOTARIZED",
            "VERSIONED_DMG",
            "MOCK_CODESIGN_STATUS",
            "MOCK_XCRUN_STATUS",
        )
        for key in controlled:
            env.pop(key, None)
        for key, value in values.items():
            if value is None:
                env.pop(key, None)
            else:
                env[key] = value
        env["PATH"] = str(self.bin) + os.pathsep + env.get("PATH", "")
        env["MOCK_LOG"] = str(self.log)
        return subprocess.run(
            ["bash", "-c", TEST_POLICY + "\n" + call],
            cwd=ROOT,
            env=env,
            capture_output=True,
            text=True,
        )

    def test_manual_unsigned_release_uses_string_comparison_for_event_input(self):
        inputs = self.workflow.split("  workflow_dispatch:\n    inputs:\n", 1)[1]
        inputs = inputs.split("\n\npermissions:", 1)[0]
        block = re.search(r"(?ms)^      allow_unsigned_release:\n(?:        .+(?:\n|$))+", inputs)
        self.assertIsNotNone(block)
        self.assertIn("type: boolean", block.group())
        self.assertIn("default: false", block.group())
        self.assertIn(
            "ALLOW_UNSIGNED_RELEASE: ${{ github.event.inputs.allow_unsigned_release == 'true' }}",
            self.workflow,
        )
        self.assertNotIn(
            "ALLOW_UNSIGNED_RELEASE: ${{ github.event.inputs.allow_unsigned_release == true }}",
            self.workflow,
        )

    def test_workflow_steps_use_shared_policy_and_publish_gate_precedes_release(self):
        require_script = self.step_script("Require release trust secrets")
        verify_script = self.step_script("Verify signed and notarized release state")
        self.assertIn("source ./scripts/release-trust-policy.sh", require_script)
        self.assertIn("require_release_trust_secrets", require_script)
        self.assertIn("source ./scripts/release-trust-policy.sh", verify_script)
        self.assertIn('verify_release_trust_state "$VERSIONED_DMG"', verify_script)

        step_names = [
            step.splitlines()[0]
            for step in re.split(r"(?m)^      - (?=name: )", self.workflow)[1:]
        ]
        self.assertLess(step_names.index("name: Require release trust secrets"), step_names.index("name: Setup Xcode"))
        self.assertLess(step_names.index("name: Notarize DMG"), step_names.index("name: Verify signed and notarized release state"))
        self.assertLess(step_names.index("name: Verify signed and notarized release state"), step_names.index("name: Compute SHA256 checksums"))
        self.assertLess(step_names.index("name: Verify signed and notarized release state"), step_names.index("name: Attest build provenance"))
        self.assertLess(step_names.index("name: Verify signed and notarized release state"), step_names.index("name: Create GitHub Release"))

    def test_secret_gate_fails_closed_for_missing_or_partial_secrets(self):
        base = {
            "HAS_SIGNING_SECRETS": "true",
            "HAS_NOTARIZATION_SECRETS": "true",
        }
        for signing, notarization in (("false", "true"), ("true", "false"), ("false", "false")):
            with self.subTest(signing=signing, notarization=notarization):
                result = self.run_policy(
                    "require_release_trust_secrets",
                    **{**base, "HAS_SIGNING_SECRETS": signing, "HAS_NOTARIZATION_SECRETS": notarization},
                )
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("Refusing to release", result.stderr)
                self.assertNotIn("APPLE_ID_PASSWORD", result.stderr)

        result = self.run_policy("require_release_trust_secrets", **base)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_secret_gate_is_fail_closed_when_unsigned_override_is_unset_or_empty(self):
        for value in (None, ""):
            with self.subTest(value=value):
                result = self.run_policy(
                    "require_release_trust_secrets",
                    ALLOW_UNSIGNED_RELEASE=value,
                    HAS_SIGNING_SECRETS="false",
                    HAS_NOTARIZATION_SECRETS="false",
                )
                self.assertNotEqual(result.returncode, 0)

    def test_secret_gate_allows_only_explicit_unsigned_opt_in(self):
        result = self.run_policy(
            "require_release_trust_secrets",
            ALLOW_UNSIGNED_RELEASE="true",
            HAS_SIGNING_SECRETS="false",
            HAS_NOTARIZATION_SECRETS="false",
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("explicitly allowed", result.stderr)

    def test_publish_gate_verifies_actual_dmg_after_state_flags(self):
        result = self.run_policy(
            'verify_release_trust_state "$VERSIONED_DMG"',
            ALLOW_UNSIGNED_RELEASE="false",
            SIGNED="1",
            NOTARIZED="1",
            VERSIONED_DMG=str(self.dmg),
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            self.log.read_text().splitlines(),
            [
                f"codesign --verify --verbose=2 {self.dmg}",
                f"xcrun stapler validate {self.dmg}",
            ],
        )

    def test_publish_gate_rejects_missing_state_before_artifact_verification(self):
        base = {"ALLOW_UNSIGNED_RELEASE": "false", "VERSIONED_DMG": str(self.dmg)}
        for signed, notarized in ((None, "1"), ("1", None), ("0", "1"), ("1", "0")):
            with self.subTest(signed=signed, notarized=notarized):
                self.log.write_text("")
                result = self.run_policy(
                    'verify_release_trust_state "$VERSIONED_DMG"',
                    **{**base, "SIGNED": signed, "NOTARIZED": notarized},
                )
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("Refusing to publish", result.stderr)
                self.assertEqual(self.log.read_text(), "")

    def test_publish_gate_rejects_missing_or_invalid_dmg(self):
        base = {"ALLOW_UNSIGNED_RELEASE": "false", "SIGNED": "1", "NOTARIZED": "1"}
        result = self.run_policy(
            'verify_release_trust_state "$VERSIONED_DMG"',
            **{**base, "VERSIONED_DMG": str(self.root / "missing.dmg")},
        )
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("signed DMG is missing", result.stderr)

        for variable in ("MOCK_CODESIGN_STATUS", "MOCK_XCRUN_STATUS"):
            with self.subTest(variable=variable):
                self.log.write_text("")
                result = self.run_policy(
                    'verify_release_trust_state "$VERSIONED_DMG"',
                    **{**base, "VERSIONED_DMG": str(self.dmg), variable: "9"},
                )
                self.assertEqual(result.returncode, 9, result.stderr)
                if variable == "MOCK_CODESIGN_STATUS":
                    self.assertNotIn("xcrun stapler", self.log.read_text())

    def test_publish_gate_allows_only_explicit_unsigned_opt_in(self):
        result = self.run_policy(
            'verify_release_trust_state "$VERSIONED_DMG"',
            ALLOW_UNSIGNED_RELEASE="true",
            SIGNED="0",
            NOTARIZED="0",
            VERSIONED_DMG=str(self.root / "missing.dmg"),
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("explicitly allowed", result.stderr)

    def test_state_flags_are_set_only_after_successful_verification(self):
        sign_script = self.step_script("Sign app with Developer ID")
        verify_pos = sign_script.index("/usr/bin/codesign --verify")
        signed_pos = sign_script.index('echo "SIGNED=1" >> "$GITHUB_ENV"')
        self.assertLess(verify_pos, signed_pos)

        notarize_script = self.step_script("Notarize app")
        staple_pos = notarize_script.index("xcrun stapler validate")
        assess_pos = notarize_script.index("spctl --assess")
        notarized_pos = notarize_script.index('echo "NOTARIZED=1" >> "$GITHUB_ENV"')
        self.assertLess(staple_pos, notarized_pos)
        self.assertLess(assess_pos, notarized_pos)


if __name__ == "__main__":
    unittest.main()
