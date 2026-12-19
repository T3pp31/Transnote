#!/usr/bin/env python3
"""Check the shared Xcode config and execute each workflow's read step locally."""

import os
from pathlib import Path
import plistlib
import re
import shutil
import subprocess
import sys
import tempfile
import textwrap
import unittest


ROOT = Path(__file__).resolve().parent.parent
REFERENCE = "${{ steps.xcode_config.outputs.version }}"


class XcodeVersionTests(unittest.TestCase):
    def setUp(self):
        temporary = tempfile.TemporaryDirectory()
        self.addCleanup(temporary.cleanup)
        self.work = Path(temporary.name)
        self.project = self.work / "project with spaces"
        (self.project / "scripts").mkdir(parents=True)
        (self.project / "Config").mkdir()
        self.reader = self.project / "scripts/read-xcode-version.py"
        self.config = self.project / "Config/toolchain.plist"
        shutil.copyfile(ROOT / "scripts/read-xcode-version.py", self.reader)
        shutil.copyfile(ROOT / "Config/toolchain.plist", self.config)

    def write_config(self, data):
        self.config.write_bytes(plistlib.dumps(data))

    def read_version(self):
        # Resolve config relative to the script, not the caller's working directory.
        return subprocess.run(
            [sys.executable, str(self.reader)], cwd=self.work,
            capture_output=True, text=True, check=False, timeout=10,
        )

    def read_composite_action_step(self):
        action = (ROOT / ".github/actions/setup-xcode-spm/action.yml").read_text(encoding="utf-8")
        steps = re.split(r"^    - ", action, flags=re.MULTILINE)[1:]
        indexes = [i for i, step in enumerate(steps) if step.startswith("name: Read Xcode version\n")]
        self.assertEqual(len(indexes), 1, "setup-xcode-spm")
        index = indexes[0]
        step = steps[index]
        self.assertIn("      id: xcode_config\n", step)
        setup = next(i for i, item in enumerate(steps) if "uses: maxim-lobanov/setup-xcode@" in item)
        self.assertLess(index, setup)
        self.assertIn(f"        xcode-version: {REFERENCE}\n", steps[setup])
        self.assertIn(
            f"key: ${{{{ inputs.spm-cache-prefix }}}}-${{{{ runner.os }}}}-xcode-{REFERENCE}-",
            action,
        )
        # SPM と DerivedData（primary key／restore-keys）のキャッシュ鍵はすべてアクション内で同じ版を使う。
        cache_lines = [line for line in action.splitlines() if "-${{ runner.os }}-xcode-" in line]
        self.assertEqual(len(cache_lines), 3)
        for line in cache_lines:
            self.assertIn(f"-xcode-{REFERENCE}-", line)
        return textwrap.dedent(step.split("      run: |\n", 1)[1])

    def read_step(self, workflow_name):
        workflow = (ROOT / f".github/workflows/{workflow_name}.yml").read_text(encoding="utf-8")
        steps = re.split(r"^      - ", workflow, flags=re.MULTILINE)[1:]
        checkout = next(i for i, item in enumerate(steps) if "uses: actions/checkout@" in item)
        self.assertNotIn("XCODE_VERSION", workflow)
        expected_prefix = {"ci": "spm", "nightly": "nightly-spm", "release": "release-spm"}[workflow_name]
        composite = [
            i for i, item in enumerate(steps)
            if "uses: ./.github/actions/setup-xcode-spm" in item
        ]
        self.assertEqual(len(composite), 1, workflow_name)
        self.assertLess(checkout, composite[0])
        self.assertIn("        id: xcode_config\n", steps[composite[0]])
        self.assertIn(f"          spm-cache-prefix: {expected_prefix}\n", steps[composite[0]])
        if workflow_name == "release":
            self.assertIn("          spm-cache-enabled: 'false'\n", steps[composite[0]])
        else:
            self.assertNotIn("spm-cache-enabled", steps[composite[0]])
        self.assertNotIn("maxim-lobanov/setup-xcode", workflow)
        # Xcode 版を含むキャッシュ鍵はアクションだけが組み立てる（ワークフローで重複させない）。
        self.assertNotIn("-${{ runner.os }}-xcode-", workflow)
        return self.read_composite_action_step()

    def run_step(self, script):
        output = self.work / "github-output"
        output.unlink(missing_ok=True)
        result = subprocess.run(
            ["bash", "-e", "-o", "pipefail", "-c", script], cwd=self.project,
            env={**os.environ, "GITHUB_OUTPUT": str(output)},
            capture_output=True, text=True, check=False, timeout=10,
        )
        return result, output.read_text(encoding="utf-8") if output.exists() else ""

    def test_repository_config_and_patch_version_from_another_directory(self):
        expected = plistlib.loads(self.config.read_bytes())["XcodeVersion"]
        for version in (expected, "99.1.2"):
            with self.subTest(version=version):
                self.write_config({"XcodeVersion": version})
                result = self.read_version()
                self.assertEqual(result.returncode, 0, result.stderr)
                self.assertEqual(result.stdout, version + "\n")
                self.assertEqual(result.stderr, "")

    def test_invalid_values_emit_no_version(self):
        for value in (None, "", "latest", "16", "16.4\nother=value", " 16.4", 16.4, True, []):
            with self.subTest(value=value):
                self.write_config({"XcodeVersion": value} if value is not None else {})
                result = self.read_version()
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(result.stdout, "")
                self.assertIn("Invalid XcodeVersion", result.stderr)
        self.write_config(["not a dictionary"])
        result = self.read_version()
        self.assertNotEqual(result.returncode, 0)
        self.assertEqual(result.stdout, "")
        self.assertIn("Invalid XcodeVersion", result.stderr)

    def test_missing_or_malformed_config_fails(self):
        for content in (None, b"not a plist", b"<?xml version='1.0'?><plist><dict>"):
            with self.subTest(content=content):
                self.config.unlink(missing_ok=True)
                if content is not None:
                    self.config.write_bytes(content)
                result = self.read_version()
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(result.stdout, "")
                self.assertIn("Failed to read", result.stderr)

    def test_all_workflows_follow_config_changes(self):
        expected = plistlib.loads(self.config.read_bytes())["XcodeVersion"]
        for workflow in ("ci", "release", "nightly"):
            script = self.read_step(workflow)
            for version in (expected, "99.1.2"):
                with self.subTest(workflow=workflow, version=version):
                    self.write_config({"XcodeVersion": version})
                    result, output = self.run_step(script)
                    self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
                    self.assertEqual(output, f"version={version}\n")

    def test_all_workflows_stop_without_output_on_bad_config(self):
        for workflow in ("ci", "release", "nightly"):
            with self.subTest(workflow=workflow):
                self.write_config({"XcodeVersion": ""})
                result, output = self.run_step(self.read_step(workflow))
                self.assertNotEqual(result.returncode, 0)
                self.assertEqual(output, "")
                self.assertIn("Invalid XcodeVersion", result.stderr)



ACTION = ROOT / ".github/actions/setup-xcode-spm/action.yml"
RESOLVE_STEP = "name: Resolve Swift Package dependencies\n"
RESTORE_STEP = "name: Restore DerivedData cache\n"
DEFAULT_BUILD_SETTINGS = {
    "PROJECT": "LocalTranscriber.xcodeproj",
    "SCHEME": "LocalTranscriber",
    "DERIVED_DATA_PATH": "DerivedData",
}
PACKAGE_RESOLVED = "LocalTranscriber.xcodeproj/project.xcworkspace/xcshareddata/swiftpm/Package.resolved"


def split_steps(text, indent):
    return re.split(rf"(?m)^{' ' * indent}- ", text)[1:]


def block_lines(step, key, indent):
    match = re.search(rf"(?m)^{' ' * indent}{key}: \|\n((?:{' ' * (indent + 2)}\S[^\n]*\n?)+)", step)
    if match is None:
        raise AssertionError(f"{key} block not found")
    return [line.strip() for line in match.group(1).splitlines()]


class SharedXcodeSetupActionTests(unittest.TestCase):
    """CI と Nightly の依存解決・DerivedData キャッシュを setup-xcode-spm へ集約していることを検証する。"""

    @classmethod
    def setUpClass(cls):
        cls.action = ACTION.read_text(encoding="utf-8")
        cls.action_steps = split_steps(cls.action, 4)
        cls.workflows = {
            path.stem: path.read_text(encoding="utf-8")
            for path in sorted((ROOT / ".github/workflows").glob("*.yml"))
        }

    def action_step(self, name):
        matches = [step for step in self.action_steps if step.startswith(name)]
        self.assertEqual(len(matches), 1, name)
        return matches[0]

    def setup_step(self, workflow_name):
        steps = split_steps(self.workflows[workflow_name], 6)
        index = next(
            i for i, step in enumerate(steps) if "uses: ./.github/actions/setup-xcode-spm" in step
        )
        return steps, index

    def run_resolve_step(self, overrides):
        script = textwrap.dedent(self.action_step(RESOLVE_STEP).split("      run: |\n", 1)[1])
        with tempfile.TemporaryDirectory() as directory:
            log = Path(directory) / "xcodebuild-args"
            env = {key: value for key, value in os.environ.items() if key not in DEFAULT_BUILD_SETTINGS}
            env.update(overrides, XCODEBUILD_LOG=str(log))
            env["RESOLVED_DERIVED_DATA_PATH"] = overrides.get(
                "DERIVED_DATA_PATH", DEFAULT_BUILD_SETTINGS["DERIVED_DATA_PATH"]
            )
            stub = 'xcodebuild() { printf "%s\\0" "$@" > "$XCODEBUILD_LOG"; }\n'
            result = subprocess.run(
                ["bash", "-c", stub + script], cwd=directory, env=env,
                capture_output=True, text=True, check=False, timeout=10,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            return log.read_text(encoding="utf-8").split("\0")[:-1]

    def run_cache_config_step(self, overrides):
        script = textwrap.dedent(
            self.action_step("name: Resolve cache configuration\n").split("      run: |\n", 1)[1]
        )
        with tempfile.TemporaryDirectory() as directory:
            output = Path(directory) / "github-output"
            env = {
                key: value
                for key, value in os.environ.items()
                if key not in {"DERIVED_DATA_PATH", "GITHUB_OUTPUT"}
            }
            env.update(overrides, GITHUB_OUTPUT=str(output))
            result = subprocess.run(
                ["bash", "-euo", "pipefail", "-c", script], cwd=ROOT, env=env,
                capture_output=True, text=True, check=False, timeout=10,
            )
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            return output.read_text(encoding="utf-8")

    def test_only_the_action_resolves_packages_and_is_opt_in(self):
        invocation = r"(?m)^\s*xcodebuild\s+-resolvePackageDependencies\b"
        for name, workflow in self.workflows.items():
            with self.subTest(workflow=name):
                self.assertIsNone(re.search(invocation, workflow))
        self.assertEqual(len(re.findall(invocation, self.action)), 1)
        self.assertRegex(
            self.action,
            r"(?m)^  resolve-package-dependencies:\n(?:    .+\n)*?    default: 'false'$",
        )
        self.assertIn(
            "      if: ${{ inputs.resolve-package-dependencies == 'true' }}\n",
            self.action_step(RESOLVE_STEP),
        )

    def test_resolution_uses_shared_defaults_and_caller_overrides(self):
        args = self.run_resolve_step({})
        self.assertEqual(args, [
            "-resolvePackageDependencies",
            "-project", DEFAULT_BUILD_SETTINGS["PROJECT"],
            "-scheme", DEFAULT_BUILD_SETTINGS["SCHEME"],
            "-derivedDataPath", DEFAULT_BUILD_SETTINGS["DERIVED_DATA_PATH"],
        ])
        # scripts/run-tests.sh・run-model-integration-tests.sh と同じく env の設定を優先する。
        overrides = {
            "PROJECT": "Project with spaces.xcodeproj",
            "SCHEME": "Scheme with spaces",
            "DERIVED_DATA_PATH": "Build output/DerivedData",
        }
        args = self.run_resolve_step(overrides)
        self.assertEqual(args, [
            "-resolvePackageDependencies",
            "-project", overrides["PROJECT"],
            "-scheme", overrides["SCHEME"],
            "-derivedDataPath", overrides["DERIVED_DATA_PATH"],
        ])
        resolve_step = self.action_step(RESOLVE_STEP)
        self.assertIn(
            "RESOLVED_DERIVED_DATA_PATH: ${{ steps.cache_config.outputs.derived-data-root }}",
            resolve_step,
        )
        self.assertIn('-derivedDataPath "$RESOLVED_DERIVED_DATA_PATH"', resolve_step)
        self.assertNotIn("${DERIVED_DATA_PATH:-DerivedData}", resolve_step)

    def test_ci_and_nightly_resolve_through_the_action_before_using_packages(self):
        consumers = {
            "ci": ("name: Verify Package.resolved is committed", "name: Run tests"),
            "nightly": ("name: Run real-model tests (normally skipped)",),
        }
        for workflow_name, names in consumers.items():
            with self.subTest(workflow=workflow_name):
                steps, index = self.setup_step(workflow_name)
                self.assertIn("          resolve-package-dependencies: 'true'\n", steps[index])
                for name in names:
                    consumer = next(i for i, step in enumerate(steps) if step.startswith(name))
                    self.assertLess(index, consumer, name)
        # Release は従来どおり依存解決を xcodebuild の自動解決に任せ、ワークフロー env を使う。
        steps, index = self.setup_step("release")
        self.assertNotIn("resolve-package-dependencies", steps[index])
        for key, value in DEFAULT_BUILD_SETTINGS.items():
            self.assertRegex(self.workflows["release"], rf"(?m)^  {key}: {re.escape(value)}$")


    def test_package_resolved_path_and_hash_are_shared_from_sbom_config(self):
        resolved = PACKAGE_RESOLVED
        result = subprocess.run(
            ["bash", "scripts/generate-sbom.sh", "--print", "PackageResolvedPath"], cwd=ROOT,
            capture_output=True, text=True, check=False, timeout=10,
        )
        self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
        self.assertEqual(result.stdout, resolved + "\n")
        self.assertEqual(result.stderr, "")

        cache_config = self.action_step("name: Resolve cache configuration\n")
        self.assertIn('bash scripts/generate-sbom.sh --print PackageResolvedPath', cache_config)
        self.assertIn('echo "package-resolved-path=$resolved_path" >> "$GITHUB_OUTPUT"', cache_config)
        self.assertNotIn("package-resolved-sha256", self.action)
        self.assertIn(
            "value: ${{ steps.cache_config.outputs.package-resolved-path }}", self.action
        )
        self.assertNotIn(resolved, self.action)
        self.assertEqual(
            self.action.count("hashFiles(steps.cache_config.outputs.package-resolved-path)"), 3
        )

        for workflow_name in ("ci", "nightly", "release"):
            with self.subTest(workflow=workflow_name):
                self.assertNotIn(resolved, self.workflows[workflow_name])
        ci_verify = next(
            step for step in split_steps(self.workflows["ci"], 6)
            if step.startswith("name: Verify Package.resolved is committed\n")
        )
        self.assertIn(
            "PACKAGE_RESOLVED_PATH: ${{ steps.xcode_config.outputs.package-resolved-path }}", ci_verify
        )

    def test_derived_data_is_restored_before_resolution_and_saved_with_same_paths(self):
        names = [step.splitlines()[0] for step in self.action_steps]
        restore = self.action_step(RESTORE_STEP)
        self.assertLess(names.index(RESTORE_STEP.strip()), names.index(RESOLVE_STEP.strip()))
        self.assertIn("      if: ${{ inputs.derived-data-cache-prefix != '' }}\n", restore)
        self.assertIn("      id: derived_data_cache\n", restore)
        self.assertRegex(restore, r"(?m)^      uses: actions/cache/restore@[0-9a-f]{40}(?: #.*)?$")
        self.assertIn(
            "value: ${{ steps.derived_data_cache.outputs.cache-primary-key }}", self.action
        )
        self.assertIn("value: ${{ steps.derived_data_cache.outputs.cache-hit }}", self.action)
        self.assertIn("-${{ github.run_id }}\n", restore)

        steps, index = self.setup_step("ci")
        self.assertIn("          derived-data-cache-prefix: dd\n", steps[index])
        save = next(step for step in steps if step.startswith("name: Save DerivedData cache\n"))
        self.assertGreater(steps.index(save), index)
        self.assertIn(
            "        if: always() && steps.xcode_config.outputs.derived-data-cache-hit != 'true'\n",
            save,
        )
        self.assertIn(
            "          key: ${{ steps.xcode_config.outputs.derived-data-cache-primary-key }}\n", save
        )
        # cache の version はパス一覧から算出されるため、復元と保存は action が公開する同一 output を使う。
        self.assertIn(
            "        path: ${{ steps.cache_config.outputs.derived-data-cache-paths }}\n", restore
        )
        self.assertIn(
            "          path: ${{ steps.xcode_config.outputs.derived-data-cache-paths }}\n", save
        )
        self.assertIn(
            "value: ${{ steps.cache_config.outputs.derived-data-cache-paths }}", self.action
        )
        cache_config = self.action_step("name: Resolve cache configuration\n")
        self.assertIn('dd_root="${DERIVED_DATA_PATH:-DerivedData}"', cache_config)
        self.assertIn('echo "derived-data-root=$dd_root" >> "$GITHUB_OUTPUT"', cache_config)
        self.assertIn('echo "derived-data-cache-paths<<EOF" >> "$GITHUB_OUTPUT"', cache_config)
        self.assertIn('echo "EOF" >> "$GITHUB_OUTPUT"', cache_config)
        self.assertIn("value: ${{ steps.cache_config.outputs.derived-data-root }}", self.action)
        for overrides, root in (
            ({}, "DerivedData"),
            ({"DERIVED_DATA_PATH": "Build output/DerivedData"}, "Build output/DerivedData"),
        ):
            with self.subTest(root=root):
                self.assertEqual(
                    self.run_cache_config_step(overrides),
                    f"package-resolved-path={PACKAGE_RESOLVED}\n"
                    f"derived-data-root={root}\n"
                    "derived-data-cache-paths<<EOF\n"
                    f"{root}/Build\n"
                    f"{root}/SourcePackages\n"
                    f"{root}/ModuleCache.noindex\n"
                    f"{root}/Index.noindex\n"
                    "EOF\n",
                )
        for workflow_name in ("nightly", "release"):
            with self.subTest(workflow=workflow_name):
                steps, index = self.setup_step(workflow_name)
                self.assertNotIn("derived-data-cache-prefix", steps[index])


if __name__ == "__main__":
    unittest.main()
