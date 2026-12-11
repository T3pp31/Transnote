#!/usr/bin/env python3
"""check-file-length.py の回帰テスト。fixture は実データではなく一時ディレクトリに書く。"""

import json
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

CHECKER = Path(__file__).with_name("check-file-length.py").resolve()

CONFIG = {"version": 1, "maxLines": 10}


def run_checker(root, *extra_args):
    return subprocess.run(
        [sys.executable, str(CHECKER), "--root", str(root), *extra_args],
        capture_output=True,
        text=True,
        check=False,
    )


def swift_file(lines):
    return "\n".join(f"// line {index}" for index in range(lines)) + "\n"


class FileLengthCheckerTests(unittest.TestCase):
    def write_fixture(self, root, files, config=CONFIG, baseline=None):
        root = Path(root)
        (root / "Config").mkdir(parents=True, exist_ok=True)
        (root / "Config/file-length.json").write_text(json.dumps(config), encoding="utf-8")
        (root / "Config/source-roots.json").write_text(
            json.dumps({"version": 1, "sourceRoots": ["LocalTranscriber"]}),
            encoding="utf-8",
        )
        if baseline is not None:
            (root / "Config/file-length-baseline.json").write_text(json.dumps(baseline), encoding="utf-8")
        for name, content in files.items():
            path = root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(content, encoding="utf-8")

    def test_small_file_passes(self):
        with tempfile.TemporaryDirectory() as work:
            self.write_fixture(work, {"LocalTranscriber/Small.swift": swift_file(5)})
            result = run_checker(work)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("OK:", result.stdout)

    def test_oversized_file_fails(self):
        with tempfile.TemporaryDirectory() as work:
            self.write_fixture(work, {"LocalTranscriber/Big.swift": swift_file(20)})
            result = run_checker(work)
            self.assertEqual(result.returncode, 1)
            self.assertIn("Big.swift: 20 lines", result.stdout)

    def test_baseline_covered_file_passes(self):
        with tempfile.TemporaryDirectory() as work:
            baseline = {"version": 1, "entries": [{"file": "LocalTranscriber/Big.swift", "lines": 20, "reason": "test"}]}
            self.write_fixture(work, {"LocalTranscriber/Big.swift": swift_file(20)}, baseline=baseline)
            result = run_checker(work)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_growth_beyond_baseline_fails(self):
        with tempfile.TemporaryDirectory() as work:
            baseline = {"version": 1, "entries": [{"file": "LocalTranscriber/Big.swift", "lines": 20, "reason": "test"}]}
            self.write_fixture(work, {"LocalTranscriber/Big.swift": swift_file(25)}, baseline=baseline)
            result = run_checker(work)
            self.assertEqual(result.returncode, 1)
            self.assertIn("grew beyond approved baseline of 20", result.stdout)

    def test_shrink_within_baseline_still_passes(self):
        with tempfile.TemporaryDirectory() as work:
            baseline = {"version": 1, "entries": [{"file": "LocalTranscriber/Big.swift", "lines": 20, "reason": "test"}]}
            self.write_fixture(work, {"LocalTranscriber/Big.swift": swift_file(15)}, baseline=baseline)
            result = run_checker(work)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_stale_entry_when_file_back_under_limit_fails(self):
        with tempfile.TemporaryDirectory() as work:
            baseline = {"version": 1, "entries": [{"file": "LocalTranscriber/Big.swift", "lines": 20, "reason": "test"}]}
            self.write_fixture(work, {"LocalTranscriber/Big.swift": swift_file(5)}, baseline=baseline)
            result = run_checker(work)
            self.assertEqual(result.returncode, 1)
            self.assertIn("no longer needed", result.stdout)

    def test_stale_entry_when_file_deleted_fails(self):
        with tempfile.TemporaryDirectory() as work:
            baseline = {"version": 1, "entries": [{"file": "LocalTranscriber/Big.swift", "lines": 20, "reason": "test"}]}
            self.write_fixture(work, {"LocalTranscriber/Other.swift": swift_file(5)}, baseline=baseline)
            result = run_checker(work)
            self.assertEqual(result.returncode, 1)
            self.assertIn("file no longer exists", result.stdout)

    def test_write_baseline_then_pass(self):
        with tempfile.TemporaryDirectory() as work:
            self.write_fixture(work, {"LocalTranscriber/Big.swift": swift_file(20)})
            result = run_checker(work, "--write-baseline")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            baseline = json.loads((Path(work) / "Config/file-length-baseline.json").read_text(encoding="utf-8"))
            self.assertEqual(baseline["entries"][0]["lines"], 20)
            result = run_checker(work)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_write_baseline_preserves_existing_reason(self):
        with tempfile.TemporaryDirectory() as work:
            baseline = {"version": 1, "entries": [{"file": "LocalTranscriber/Big.swift", "lines": 30, "reason": "keep-me"}]}
            self.write_fixture(work, {"LocalTranscriber/Big.swift": swift_file(20)}, baseline=baseline)
            result = run_checker(work, "--write-baseline")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            baseline = json.loads((Path(work) / "Config/file-length-baseline.json").read_text(encoding="utf-8"))
            self.assertEqual(baseline["entries"][0]["reason"], "keep-me")


    def test_per_checker_source_roots_are_configuration_error(self):
        with tempfile.TemporaryDirectory() as work:
            config = {"version": 1, "maxLines": 10, "sourceRoots": ["LocalTranscriber"]}
            self.write_fixture(work, {"LocalTranscriber/Small.swift": swift_file(5)}, config=config)
            result = run_checker(work)
            self.assertEqual(result.returncode, 2)
            self.assertIn("Config/source-roots.json", result.stderr)

    def test_legacy_singular_source_root_is_configuration_error(self):
        with tempfile.TemporaryDirectory() as work:
            config = {"version": 1, "maxLines": 10, "sourceRoot": "LocalTranscriber"}
            self.write_fixture(work, {"LocalTranscriber/Small.swift": swift_file(5)}, config=config)
            result = run_checker(work)
            self.assertEqual(result.returncode, 2)
            self.assertIn("Config/source-roots.json", result.stderr)

    def test_missing_shared_source_roots_fails(self):
        with tempfile.TemporaryDirectory() as work:
            self.write_fixture(work, {"LocalTranscriber/Small.swift": swift_file(5)})
            (Path(work) / "Config/source-roots.json").unlink()
            result = run_checker(work)
            self.assertEqual(result.returncode, 2)
            self.assertIn("source-roots config not found", result.stderr)

    def test_duplicate_shared_source_roots_fail(self):
        with tempfile.TemporaryDirectory() as work:
            self.write_fixture(work, {"LocalTranscriber/Small.swift": swift_file(5)})
            (Path(work) / "Config/source-roots.json").write_text(
                json.dumps({"version": 1, "sourceRoots": ["LocalTranscriber", "LocalTranscriber"]}),
                encoding="utf-8",
            )
            result = run_checker(work)
            self.assertEqual(result.returncode, 2)
            self.assertIn("duplicate entries", result.stderr)

    def test_missing_config_fails(self):
        with tempfile.TemporaryDirectory() as work:
            result = run_checker(work)
            self.assertEqual(result.returncode, 2)
            self.assertIn("not found", result.stderr)

    def test_invalid_max_lines_fails(self):
        with tempfile.TemporaryDirectory() as work:
            self.write_fixture(work, {"LocalTranscriber/Small.swift": swift_file(5)}, config={"version": 1, "maxLines": 0})
            result = run_checker(work)
            self.assertEqual(result.returncode, 2)
            self.assertIn("maxLines", result.stderr)

    def test_non_swift_files_are_ignored(self):
        with tempfile.TemporaryDirectory() as work:
            self.write_fixture(work, {"LocalTranscriber/notes.md": "\n".join(["x"] * 100) + "\n", "LocalTranscriber/Small.swift": swift_file(5)})
            result = run_checker(work)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_file_without_trailing_newline_counts_last_line(self):
        with tempfile.TemporaryDirectory() as work:
            content = "\n".join(f"// line {index}" for index in range(15))
            self.write_fixture(work, {"LocalTranscriber/Big.swift": content})
            result = run_checker(work)
            self.assertEqual(result.returncode, 1)
            self.assertIn("Big.swift: 15 lines", result.stdout)

    def test_duplicate_baseline_entries_fail(self):
        with tempfile.TemporaryDirectory() as work:
            baseline = {
                "version": 1,
                "entries": [
                    {"file": "LocalTranscriber/Big.swift", "lines": 20, "reason": "a"},
                    {"file": "LocalTranscriber/Big.swift", "lines": 20, "reason": "b"},
                ],
            }
            self.write_fixture(work, {"LocalTranscriber/Big.swift": swift_file(20)}, baseline=baseline)
            result = run_checker(work)
            self.assertEqual(result.returncode, 2)
            self.assertIn("duplicate entry", result.stderr)


if __name__ == "__main__":
    unittest.main()
