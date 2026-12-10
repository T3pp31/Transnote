#!/usr/bin/env python3
"""check-feature-map.py の回帰テスト。fixture は実データではなく一時ディレクトリに書く。"""

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

CHECKER = Path(__file__).with_name("check-feature-map.py").resolve()

VALID_MAP = """
features:
  - id: transcript-export
    name: 書き出し
    summary: テキストのエクスポート
    user_surface: メインウィンドウ
    verify:
      automated: [TranscriptExportTests]
"""

TEST_CLASS = "final class TranscriptExportTests: XCTestCase {\n}\n"


def run_checker(root):
    return subprocess.run(
        [sys.executable, str(CHECKER), "--root", str(root)],
        capture_output=True,
        text=True,
        check=False,
    )


class FeatureMapCheckerTests(unittest.TestCase):
    def write_fixture(self, root, feature_map, test_files=None):
        root = Path(root)
        (root / "docs").mkdir(parents=True, exist_ok=True)
        (root / "docs/feature-map.yml").write_text(feature_map, encoding="utf-8")
        tests_dir = root / "LocalTranscriberTests"
        tests_dir.mkdir(parents=True, exist_ok=True)
        for name, content in (test_files or {"TranscriptExportTests.swift": TEST_CLASS}).items():
            (tests_dir / name).write_text(content, encoding="utf-8")

    def test_valid_map_passes(self):
        with tempfile.TemporaryDirectory() as work:
            self.write_fixture(work, VALID_MAP)
            result = run_checker(work)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("OK:", result.stdout)

    def test_unresolved_automated_ref_fails(self):
        with tempfile.TemporaryDirectory() as work:
            self.write_fixture(work, VALID_MAP, {"Other.swift": "final class OtherTests: XCTestCase {\n}\n"})
            result = run_checker(work)
            self.assertEqual(result.returncode, 1)
            self.assertIn("matches no XCTestCase class", result.stdout)

    def test_duplicate_id_fails(self):
        with tempfile.TemporaryDirectory() as work:
            doubled = VALID_MAP + VALID_MAP.split("features:\n", 1)[1].replace(
                "  - id:", "  - id:", 1
            ).join(["", ""])
            # 同じ id のエントリを2つ並べる
            entry = VALID_MAP.split("features:\n", 1)[1]
            self.write_fixture(work, "features:\n" + entry + entry)
            result = run_checker(work)
            self.assertEqual(result.returncode, 1)
            self.assertIn("duplicate id", result.stdout)

    def test_missing_required_key_fails(self):
        with tempfile.TemporaryDirectory() as work:
            broken = VALID_MAP.replace("    summary: テキストのエクスポート\n", "")
            self.write_fixture(work, broken)
            result = run_checker(work)
            self.assertEqual(result.returncode, 1)
            self.assertIn("missing required key 'summary'", result.stdout)

    def test_empty_automated_and_manual_fails(self):
        with tempfile.TemporaryDirectory() as work:
            broken = VALID_MAP.replace("      automated: [TranscriptExportTests]\n", "").replace("verify:\n", "verify: {}\n").replace("    verify: {}", "    verify: {}")
            self.write_fixture(work, broken)
            result = run_checker(work)
            self.assertEqual(result.returncode, 1)
            self.assertIn("neither automated tests nor a manual verification note", result.stdout)

    def test_mainactor_final_class_is_indexed(self):
        with tempfile.TemporaryDirectory() as work:
            self.write_fixture(
                work,
                VALID_MAP,
                {"TranscriptExportTests.swift": "@MainActor final class TranscriptExportTests: XCTestCase {\n}\n"},
            )
            result = run_checker(work)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_commented_out_class_is_not_indexed(self):
        with tempfile.TemporaryDirectory() as work:
            self.write_fixture(
                work,
                VALID_MAP,
                {"TranscriptExportTests.swift": "// final class TranscriptExportTests: XCTestCase {\n"},
            )
            result = run_checker(work)
            self.assertEqual(result.returncode, 1)
            self.assertIn("matches no XCTestCase class", result.stdout)

    def test_ui_test_class_is_indexed_from_ui_tests_target(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            self.write_fixture(
                work,
                VALID_MAP.replace("TranscriptExportTests", "ExportUITests"),
                {},
            )
            ui_tests_dir = root / "LocalTranscriberUITests"
            ui_tests_dir.mkdir(parents=True, exist_ok=True)
            (ui_tests_dir / "ExportUITests.swift").write_text(
                "final class ExportUITests: XCTestCase {\n}\n", encoding="utf-8"
            )
            result = run_checker(work)
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)

    def test_index_test_classes_reports_target_per_class(self):
        import importlib.util

        module_path = Path(__file__).with_name("check-feature-map.py").resolve()
        spec = importlib.util.spec_from_file_location("check_feature_map", module_path)
        module = importlib.util.module_from_spec(spec)
        spec.loader.exec_module(module)

        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            unit_dir = root / "LocalTranscriberTests"
            unit_dir.mkdir(parents=True)
            (unit_dir / "UnitExampleTests.swift").write_text(
                "final class UnitExampleTests: XCTestCase {\n}\n", encoding="utf-8"
            )
            ui_dir = root / "LocalTranscriberUITests"
            ui_dir.mkdir(parents=True)
            (ui_dir / "UIExampleTests.swift").write_text(
                "final class UIExampleTests: XCTestCase {\n}\n", encoding="utf-8"
            )
            index = module.index_test_classes(root)
            self.assertEqual(index.get("UnitExampleTests"), "LocalTranscriberTests")
            self.assertEqual(index.get("UIExampleTests"), "LocalTranscriberUITests")


if __name__ == "__main__":
    unittest.main()
