#!/usr/bin/env python3
"""Run Nightly/Release model-test steps with local xcodebuild/xcresulttool stubs."""

import json
import os
from pathlib import Path
import re
import shutil
import subprocess
import tempfile
import textwrap
import unittest


ROOT = Path(__file__).resolve().parent.parent
DOWNLOAD = "LocalTranscriberTests/ModelDownloadIntegrationTests"
LOAD = "LocalTranscriberTests/ModelAvailabilityPathTests/testWhisperKitLoadsFromDetectedModelFolder"
SMOKE = "LocalTranscriberTests/TranscriptionSmokeTests/testSmokeTranscriptionWithFixtureIfAvailable"


def model_test_steps(workflow_name):
    # Exercise the workflow step and the shared script it invokes.
    workflow = (ROOT / f".github/workflows/{workflow_name}.yml").read_text(encoding="utf-8")
    steps = re.split(r"^      - name: ", workflow, flags=re.MULTILINE)
    scripts = []
    for step in steps:
        if step.splitlines()[0] not in (
            "Run real-model tests (normally skipped)",
            "Run real-model tests (release gate)",
            "Verify real-model tests executed",
        ):
            continue
        script = step.split("        run: |\n", 1)[1]
        scripts.append(textwrap.dedent(script))
    if not scripts:
        raise AssertionError(f"{workflow_name} model-test steps not found")
    # 呼び出しは置換せず、run_workflow() がコピーした共有スクリプトを実際に起動する。
    return "\n".join(scripts)

STUB = r'''#!/usr/bin/env python3
import json
import os
from pathlib import Path
import sys

tool = sys.argv[1]
args = sys.argv[2:]
if tool == "xcodebuild":
    assert args[0] == "test", args
    assert os.environ["RUN_MODEL_INTEGRATION_TESTS"] == "1"
    assert os.environ["TEST_RUNNER_RUN_MODEL_INTEGRATION_TESTS"] == "1"
    assert os.environ["RUN_WHISPER_SMOKE_TEST"] == "1"
    assert os.environ["TEST_RUNNER_RUN_WHISPER_SMOKE_TEST"] == "1"
    with open("invocations.jsonl", "a", encoding="utf-8") as log:
        log.write(json.dumps(args) + "\n")
    failure_selector = os.environ.get("TOOL_FAILURE_SELECTOR", "")
    if os.environ.get("TOOL_FAILURE") == "xcodebuild" and (
        not failure_selector or f"-only-testing:{failure_selector}" in args
    ):
        sys.exit(65)
    selectors = [arg.split(":", 1)[1] for arg in args if arg.startswith("-only-testing:")]
    assert selectors, args
    total = passed = expected = skipped = 0
    for selector in selectors:
        assert selector in json.loads(os.environ["TEST_SELECTORS"]), selector
        count = 2 if selector.endswith("ModelDownloadIntegrationTests") else 1
        mode = json.loads(os.environ["TEST_MODES"]).get(selector, "passed")
        if mode == "missing":
            continue
        total += count
        if mode == "passed":
            passed += count
        elif mode == "expectedFailure":
            expected += count
        elif mode == "skipped":
            skipped += count
    bundle = Path(args[args.index("-resultBundlePath") + 1])
    bundle.mkdir(parents=True)
    summary = {
        "totalTestCount": total,
        "devicesAndConfigurations": [{
            "passedTests": passed, "failedTests": 0, "expectedFailures": expected,
            "skippedTests": skipped,
        }],
    }
    (bundle / "summary.json").write_text(json.dumps(summary), encoding="utf-8")
else:
    assert args[:4] == ["xcresulttool", "get", "test-results", "summary"], args
    assert "--compact" in args, args
    if os.environ.get("TOOL_FAILURE") == "xcresulttool":
        sys.exit(1)
    if os.environ.get("TOOL_FAILURE") == "invalid-json":
        print("not JSON")
    else:
        bundle = Path(args[args.index("--path") + 1])
        print((bundle / "summary.json").read_text(encoding="utf-8"))
'''


class NightlyWorkflowSecurityTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        cls.workflow = (ROOT / ".github/workflows/nightly.yml").read_text(encoding="utf-8")

    def test_token_permissions_are_explicitly_read_only(self):
        self.assertRegex(self.workflow, r"(?m)^permissions:\n  contents: read\n(?=\n|\Z)")
        # Job-level permissions would override the workflow-level restriction.
        self.assertNotRegex(self.workflow, r"(?m)^ +permissions:")

    def test_all_action_references_are_full_commit_shas(self):
        actions = re.findall(r"(?m)^ +(?:- )?uses: (\S+)", self.workflow)
        self.assertTrue(actions, "nightly action steps not found")
        for action in actions:
            with self.subTest(action=action):
                if action.startswith("./.github/actions/"):
                    action_file = ROOT / action.removeprefix("./") / "action.yml"
                    self.assertTrue(action_file.is_file(), f"local action not found: {action_file}")
                    nested = re.findall(r"(?m)^ +(?:- )?uses: (\S+)", action_file.read_text(encoding="utf-8"))
                    self.assertTrue(nested, f"no external actions found in {action_file}")
                    for nested_action in nested:
                        self.assertRegex(nested_action, r"^[^@]+@[0-9a-f]{40}$")
                else:
                    self.assertRegex(action, r"^[^@]+@[0-9a-f]{40}$")

    def test_checkouts_do_not_persist_credentials(self):
        steps = re.split(r"(?m)^      - ", self.workflow)[1:]
        checkouts = [
            step for step in steps
            if re.search(r"(?m)^(?:uses:|        uses:) actions/checkout@", step)
        ]
        self.assertTrue(checkouts, "nightly checkout step not found")
        for step in checkouts:
            self.assertRegex(step, r"(?m)^        with:\n")
            self.assertRegex(step, r"(?m)^          persist-credentials: false$")


class NightlyWorkflowTests(unittest.TestCase):
    workflow_name = "nightly"

    def run_workflow(self, modes=None, tool_failure="", failure_selector="", override_settings=True):
        with tempfile.TemporaryDirectory() as directory:
            work = Path(directory)
            stub = work / "tool-stub.py"
            stub.write_text(STUB, encoding="utf-8")
            env = {
                **os.environ,
                "TOOL_STUB": str(stub),
                "RUN_MODEL_INTEGRATION_TESTS": "1",
                "TEST_RUNNER_RUN_MODEL_INTEGRATION_TESTS": "1",
                "RUN_WHISPER_SMOKE_TEST": "1",
                "TEST_RUNNER_RUN_WHISPER_SMOKE_TEST": "1",
                "TEST_SELECTORS": json.dumps([DOWNLOAD, LOAD, SMOKE]),
                "TEST_MODES": json.dumps(modes or {}),
                "TOOL_FAILURE": tool_failure,
                "TOOL_FAILURE_SELECTOR": failure_selector,
                "GATE_NAME": self.workflow_name,
            }
            for key in ("PROJECT", "SCHEME", "DERIVED_DATA_PATH", "RESULT_ROOT"):
                env.pop(key, None)
            if override_settings:
                env.update({
                    "PROJECT": "Test Project.xcodeproj",
                    "SCHEME": "Test Scheme",
                    "DERIVED_DATA_PATH": "Test DerivedData",
                })
            # ワークフローは scripts/ 配下の共有スクリプトを呼ぶため、同じ配置で用意する。
            (work / "scripts").mkdir()
            shutil.copyfile(
                ROOT / "scripts/run-model-integration-tests.sh",
                work / "scripts/run-model-integration-tests.sh",
            )
            wrappers = '''
xcodebuild() { python3 "$TOOL_STUB" xcodebuild "$@"; }
xcrun() { python3 "$TOOL_STUB" xcrun "$@"; }
export -f xcodebuild xcrun
'''
            result = subprocess.run(
                ["bash", "-e", "-o", "pipefail", "-c", wrappers + model_test_steps(self.workflow_name)],
                cwd=work, env=env, capture_output=True, text=True, timeout=30,
            )
            log = work / "invocations.jsonl"
            invocations = [json.loads(line) for line in log.read_text().splitlines()] if log.exists() else []
            return result, invocations

    def test_all_selectors_execute_in_separate_bundles(self):
        result, invocations = self.run_workflow()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(len(invocations), 3)
        self.assertEqual(
            [[arg for arg in args if arg.startswith("-only-testing:")] for args in invocations],
            [[f"-only-testing:{DOWNLOAD}"], [f"-only-testing:{LOAD}"], [f"-only-testing:{SMOKE}"]],
        )
        bundles = [args[args.index("-resultBundlePath") + 1] for args in invocations]
        self.assertEqual(len(set(bundles)), 3)

    def test_either_missing_selector_fails_even_when_the_other_can_pass(self):
        for selector in (DOWNLOAD, LOAD, SMOKE):
            with self.subTest(selector=selector):
                result, _ = self.run_workflow({selector: "missing"})
                self.assertNotEqual(result.returncode, 0, result.stdout)
                self.assertIn(
                    f"FAIL: {self.workflow_name} real-model tests did not execute for {selector}",
                    result.stderr,
                )

    def test_either_fully_skipped_selector_fails(self):
        for selector in (DOWNLOAD, LOAD, SMOKE):
            with self.subTest(selector=selector):
                result, _ = self.run_workflow({selector: "skipped"})
                self.assertNotEqual(result.returncode, 0, result.stdout)
                self.assertIn("FAIL:", result.stderr)
                self.assertIn(selector, result.stderr)

    def test_all_missing_fails(self):
        result, _ = self.run_workflow({DOWNLOAD: "missing", LOAD: "missing", SMOKE: "missing"})
        self.assertNotEqual(result.returncode, 0, result.stdout)
        self.assertIn("FAIL:", result.stderr)

    def test_expected_failures_still_count_as_executed(self):
        result, _ = self.run_workflow({DOWNLOAD: "expectedFailure", LOAD: "expectedFailure", SMOKE: "expectedFailure"})
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_workflow_forwards_model_flag_to_test_runner(self):
        workflow = (ROOT / f".github/workflows/{self.workflow_name}.yml").read_text()
        steps = re.split(r"^      - name: ", workflow, flags=re.MULTILINE)
        gate = next(step for step in steps if step.splitlines()[0] in (
            "Run real-model tests (normally skipped)", "Run real-model tests (release gate)",
        ))
        header = gate.split("        run: |\n", 1)[0]
        self.assertRegex(header, r"(?m)^          TEST_RUNNER_RUN_MODEL_INTEGRATION_TESTS: ['\"]1['\"]$")
        self.assertRegex(header, r"(?m)^          TEST_RUNNER_RUN_WHISPER_SMOKE_TEST: ['\"]1['\"]$")

    def test_workflow_delegates_to_shared_script(self):
        workflow = (ROOT / f".github/workflows/{self.workflow_name}.yml").read_text()
        steps = re.split(r"^      - name: ", workflow, flags=re.MULTILINE)
        gate = next(step for step in steps if step.splitlines()[0] in (
            "Run real-model tests (normally skipped)", "Run real-model tests (release gate)",
        ))
        body = gate.split("        run: |\n", 1)[1]
        self.assertIn("bash scripts/run-model-integration-tests.sh", body)
        self.assertNotIn("xcodebuild test", body, "ゲート処理をワークフローへ重複させないこと")
        self.assertIn(
            f"GATE_NAME: {self.workflow_name}",
            gate.split("        run: |\n", 1)[0],
        )

    def test_either_xcodebuild_failure_stops_the_gate(self):
        for selector in (DOWNLOAD, LOAD, SMOKE):
            with self.subTest(selector=selector):
                result, invocations = self.run_workflow(
                    tool_failure="xcodebuild", failure_selector=selector,
                )
                self.assertEqual(result.returncode, 65, result.stdout + result.stderr)
                self.assertIn(f"-only-testing:{selector}", invocations[-1])

    def test_tool_and_json_errors_are_not_hidden(self):
        for failure in ("xcodebuild", "xcresulttool", "invalid-json"):
            with self.subTest(failure=failure):
                result, _ = self.run_workflow(tool_failure=failure)
                self.assertNotEqual(result.returncode, 0, result.stdout)

    def test_default_build_settings_when_workflow_does_not_override(self):
        # Nightly は PROJECT 等を設定しないため、共有スクリプトの既定値が実効設定になる。
        if self.workflow_name != "nightly":
            self.skipTest("release はワークフローの env で設定する")
        result, invocations = self.run_workflow(override_settings=False)
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        for args in invocations:
            for flag, value in (
                ("-project", "LocalTranscriber.xcodeproj"),
                ("-scheme", "LocalTranscriber"),
                ("-derivedDataPath", "DerivedData"),
            ):
                self.assertEqual(args[args.index(flag) + 1], value)


class ReleaseModelWorkflowTests(NightlyWorkflowTests):
    workflow_name = "release"

    def test_gate_is_required_before_archive_and_publication(self):
        workflow = (ROOT / ".github/workflows/release.yml").read_text(encoding="utf-8")
        steps = re.split(r"^      - name: ", workflow, flags=re.MULTILINE)
        names = [step.splitlines()[0] for step in steps]
        gate_name = "Run real-model tests (release gate)"
        self.assertIn(gate_name, names)
        gate_index = names.index(gate_name)
        gate = steps[gate_index]
        header = gate.split("        run: |\n", 1)[0]
        self.assertRegex(header, r"(?m)^          RUN_MODEL_INTEGRATION_TESTS: ['\"]1['\"]$")
        # Conditions or ignored failures must not turn the gate into an optional check.
        self.assertNotRegex(header, r"(?m)^        (if|continue-on-error):")
        self.assertNotRegex(steps[0], r"(?m)^    (if|continue-on-error):")
        for name in ("Archive Release build", "Create DMG", "Create GitHub Release"):
            index = names.index(name)
            self.assertGreater(index, gate_index)
            self.assertNotRegex(steps[index], r"(?m)^        if:")

    def test_gate_uses_existing_release_build_settings(self):
        result, invocations = self.run_workflow()
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        for args in invocations:
            for flag, value in (
                ("-project", "Test Project.xcodeproj"),
                ("-scheme", "Test Scheme"),
                ("-derivedDataPath", "Test DerivedData"),
                ("-destination", "platform=macOS"),
            ):
                self.assertEqual(args[args.index(flag) + 1], value)
            self.assertIn("CODE_SIGNING_ALLOWED=NO", args)
            self.assertFalse(any(arg.startswith("-skip-testing:") for arg in args))


if __name__ == "__main__":
    unittest.main()
