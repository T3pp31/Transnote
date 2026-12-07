#!/usr/bin/env python3
"""Release signing/notarization fail-closed policy regression tests."""

import os
from pathlib import Path
import re
import subprocess
import textwrap
import unittest

ROOT = Path(__file__).resolve().parent.parent


class ReleaseTrustPolicyTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.workflow = (ROOT / ".github/workflows/release.yml").read_text(encoding="utf-8")

    def step_script(self, name):
        step = self.workflow.split(f"      - name: {name}\n", 1)[1]
        step = step.split("\n      - name:", 1)[0]
        return textwrap.dedent(step.split("        run: |\n", 1)[1])

    def run_script(self, name, **values):
        env = dict(os.environ)
        for key in ("ALLOW_UNSIGNED_RELEASE", "HAS_SIGNING_SECRETS", "HAS_NOTARIZATION_SECRETS", "SIGNED", "NOTARIZED"):
            env.pop(key, None)
        env.update({key: value for key, value in values.items()})
        return subprocess.run(
            ["bash", "-c", self.step_script(name)],
            cwd=ROOT,
            env=env,
            capture_output=True,
            text=True,
        )

    def test_manual_unsigned_release_requires_explicit_boolean_input(self):
        inputs = self.workflow.split("  workflow_dispatch:\n    inputs:\n", 1)[1]
        inputs = inputs.split("\n\npermissions:", 1)[0]
        block = re.search(r"(?ms)^      allow_unsigned_release:\n(?:        .+(?:\n|$))+", inputs)
        self.assertIsNotNone(block)
        self.assertIn("type: boolean", block.group())
        self.assertIn("default: false", block.group())
        self.assertIn(
            "ALLOW_UNSIGNED_RELEASE: ${{ github.event.inputs.allow_unsigned_release == true }}",
            self.workflow,
        )

    def test_secret_gate_fails_closed_before_expensive_release_steps(self):
        step_names = [
            step.splitlines()[0]
            for step in re.split(r"(?m)^      - (?=name: )", self.workflow)[1:]
        ]
        self.assertLess(step_names.index("name: Require release trust secrets"), step_names.index("name: Setup Xcode"))
        self.assertLess(step_names.index("name: Require release trust secrets"), step_names.index("name: Run tests"))

        base = {
            "ALLOW_UNSIGNED_RELEASE": "false",
            "HAS_SIGNING_SECRETS": "true",
            "HAS_NOTARIZATION_SECRETS": "true",
        }
        for signing, notarization in (("false", "true"), ("true", "false"), ("false", "false")):
            with self.subTest(signing=signing, notarization=notarization):
                result = self.run_script(
                    "Require release trust secrets",
                    **{**base, "HAS_SIGNING_SECRETS": signing, "HAS_NOTARIZATION_SECRETS": notarization},
                )
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("Refusing to release", result.stderr)
                self.assertNotIn("APPLE_ID_PASSWORD", result.stderr)

        result = self.run_script("Require release trust secrets", **base)
        self.assertEqual(result.returncode, 0, result.stderr)

    def test_secret_gate_allows_only_explicit_unsigned_opt_in(self):
        result = self.run_script(
            "Require release trust secrets",
            ALLOW_UNSIGNED_RELEASE="true",
            HAS_SIGNING_SECRETS="false",
            HAS_NOTARIZATION_SECRETS="false",
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("explicitly allowed", result.stderr)

    def test_publish_gate_rechecks_signed_and_notarized_state(self):
        step_names = [
            step.splitlines()[0]
            for step in re.split(r"(?m)^      - (?=name: )", self.workflow)[1:]
        ]
        self.assertLess(step_names.index("name: Notarize DMG"), step_names.index("name: Verify signed and notarized release state"))
        self.assertLess(step_names.index("name: Verify signed and notarized release state"), step_names.index("name: Compute SHA256 checksums"))
        self.assertLess(step_names.index("name: Verify signed and notarized release state"), step_names.index("name: Attest build provenance"))

        base = {"ALLOW_UNSIGNED_RELEASE": "false", "SIGNED": "1", "NOTARIZED": "1"}
        result = self.run_script("Verify signed and notarized release state", **base)
        self.assertEqual(result.returncode, 0, result.stderr)

        for signed, notarized in (("0", "1"), ("1", "0"), ("0", "0")):
            with self.subTest(signed=signed, notarized=notarized):
                result = self.run_script(
                    "Verify signed and notarized release state",
                    **{**base, "SIGNED": signed, "NOTARIZED": notarized},
                )
                self.assertNotEqual(result.returncode, 0)
                self.assertIn("Refusing to publish", result.stderr)

    def test_publish_gate_allows_only_explicit_unsigned_opt_in(self):
        result = self.run_script(
            "Verify signed and notarized release state",
            ALLOW_UNSIGNED_RELEASE="true",
            SIGNED="0",
            NOTARIZED="0",
        )
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertIn("explicitly allowed", result.stderr)


if __name__ == "__main__":
    unittest.main()
