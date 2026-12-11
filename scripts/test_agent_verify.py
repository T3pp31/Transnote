#!/usr/bin/env python3
"""scripts/agent-verify の引数・feature 解決・設定整合を検証する回帰テスト。"""

import importlib.machinery
import importlib.util
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPT_PATH = ROOT / "scripts/agent-verify"
LOADER = importlib.machinery.SourceFileLoader("agent_verify", str(SCRIPT_PATH))
SPEC = importlib.util.spec_from_loader("agent_verify", LOADER)
AGENT_VERIFY = importlib.util.module_from_spec(SPEC)
LOADER.exec_module(AGENT_VERIFY)


class AgentVerifyTests(unittest.TestCase):
    def test_xctest_passes_unit_mode_to_run_tests(self):
        self.assertEqual(
            AGENT_VERIFY.CHECKS["xctest"]["command"],
            ["bash", "scripts/run-tests.sh", "unit"],
        )

    def test_fast_includes_site_and_readme_version(self):
        self.assertIn("site", AGENT_VERIFY.FAST)
        self.assertIn("readme-version", AGENT_VERIFY.FAST)
        self.assertIn("feature-map", AGENT_VERIFY.FAST)
        self.assertIn("ui-test-contract", AGENT_VERIFY.FAST)
        self.assertIn("run-tests-tests", AGENT_VERIFY.FAST)

    def test_ui_test_signs_runner_ad_hoc(self):
        command = AGENT_VERIFY.CHECKS["ui-test"]["command"]
        self.assertIn("CODE_SIGNING_ALLOWED=YES", command)
        self.assertIn("CODE_SIGN_IDENTITY=-", command)
        self.assertNotIn("CODE_SIGNING_ALLOWED=NO", command)

    def test_build_feature_test_command_resolves_only_testing_flags(self):
        command = AGENT_VERIFY.build_feature_test_command("transcript-export", root=ROOT)
        self.assertEqual(command[:2], ["xcodebuild", "test"])
        self.assertIn("-only-testing:LocalTranscriberTests/ExportServiceTests", command)
        self.assertIn("-only-testing:LocalTranscriberTests/MainWindowViewModelExportTests", command)

    def test_build_feature_test_command_resolves_ui_test_target_and_signing(self):
        command = AGENT_VERIFY.build_feature_test_command("transcript-export", root=ROOT)
        self.assertIn("-only-testing:LocalTranscriberUITests/ExportUITests", command)
        # UI テスト runner の起動には ad-hoc 署名が必要
        self.assertIn("CODE_SIGNING_ALLOWED=YES", command)
        self.assertIn("CODE_SIGN_IDENTITY=-", command)

    def test_build_feature_test_command_without_ui_tests_disables_signing(self):
        command = AGENT_VERIFY.build_feature_test_command("settings-storage", root=ROOT)
        self.assertIn("CODE_SIGNING_ALLOWED=NO", command)
        self.assertNotIn("CODE_SIGNING_ALLOWED=YES", command)

    def test_unknown_feature_id_raises_with_available_ids(self):
        with self.assertRaises(ValueError) as ctx:
            AGENT_VERIFY.build_feature_test_command("nonexistent-feature", root=ROOT)
        self.assertIn("unknown feature id", str(ctx.exception))
        self.assertIn("transcript-export", str(ctx.exception))


if __name__ == "__main__":
    unittest.main()
