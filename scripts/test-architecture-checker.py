#!/usr/bin/env python3

import contextlib
import importlib.util
import io
import json
import tempfile
import unittest
from pathlib import Path
import sys


MODULE_PATH = Path(__file__).with_name("check-architecture.py")
sys.path.insert(0, str(MODULE_PATH.parent))
SPEC = importlib.util.spec_from_file_location("check_architecture", MODULE_PATH)
CHECKER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(CHECKER)


class ArchitectureCheckerTests(unittest.TestCase):
    def make_config(self):
        return {
            "version": 1,
            "layers": {
                "presentation": {"paths": ["LocalTranscriber/Presentation"]},
                "services": {"paths": ["LocalTranscriber/Services"]},
            },
            "rules": [
                {
                    "id": "TEST-IMPORTS",
                    "layers": ["presentation"],
                    "kind": "forbidden_imports",
                    "imports": ["SwiftUI", "WhisperKit"],
                    "message": "imports are restricted",
                    "fix": "use the approved boundary",
                },
                {
                    "id": "TEST-SYMBOLS",
                    "layers": ["presentation"],
                    "kind": "forbidden_symbols",
                    "symbols": ["FileManager", "UserDefaults"],
                    "message": "capabilities are restricted",
                    "fix": "inject a port",
                },
                {
                    "id": "TEST-SINGLETON",
                    "layers": ["presentation", "services"],
                    "kind": "forbidden_patterns",
                    "patterns": [
                        {"name": "AppSettings.shared", "pattern": r"\bAppSettings\.shared\b"}
                    ],
                    "exempt_files": ["LocalTranscriber/Presentation/Allowed.swift"],
                    "message": "singletons are restricted",
                    "fix": "inject from the composition root",
                },
            ],
        }

    def write_fixture(self, root, files, config=None, baseline_entries=None):
        config = config or self.make_config()
        (root / "Config").mkdir(parents=True, exist_ok=True)
        (root / "Config/architecture.json").write_text(json.dumps(config), encoding="utf-8")
        (root / "Config/source-roots.json").write_text(
            json.dumps({"version": 1, "sourceRoots": ["LocalTranscriber"]}),
            encoding="utf-8",
        )
        (root / "Config/architecture-baseline.json").write_text(
            json.dumps({"version": 1, "entries": baseline_entries or []}),
            encoding="utf-8",
        )
        for name, contents in files.items():
            path = root / name
            path.parent.mkdir(parents=True, exist_ok=True)
            path.write_text(contents, encoding="utf-8")

    def run_checker(self, root, *extra_args):
        stdout = io.StringIO()
        stderr = io.StringIO()
        argv = ["--root", str(root), *extra_args]
        with contextlib.redirect_stdout(stdout), contextlib.redirect_stderr(stderr):
            status = CHECKER.main(argv)
        return status, stdout.getvalue(), stderr.getvalue()


    def test_symbol_sets_merge_with_inline_symbols_and_deduplicate(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            config = self.make_config()
            config["symbolSets"] = {"platformCapabilities": ["FileManager", "UserDefaults"]}
            config["rules"][1]["symbols"] = ["UserDefaults"]
            config["rules"][1]["symbolSets"] = ["platformCapabilities"]
            self.write_fixture(
                root,
                {
                    "LocalTranscriber/Presentation/View.swift": (
                        "let manager = FileManager.default\n"
                        "let defaults = UserDefaults.standard\n"
                    )
                },
                config=config,
            )

            status, stdout, _ = self.run_checker(root)

            self.assertEqual(status, 1)
            self.assertIn("TEST-SYMBOLS: FileManager", stdout)
            self.assertEqual(stdout.count("TEST-SYMBOLS: UserDefaults"), 1, stdout)

    def test_exempt_file_sets_merge_with_inline_exempt_files(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            config = self.make_config()
            config["exemptFileSets"] = {"approvedFiles": ["LocalTranscriber/Presentation/SetAllowed.swift"]}
            config["rules"][2]["exempt_files"] = ["LocalTranscriber/Presentation/InlineAllowed.swift"]
            config["rules"][2]["exemptFileSets"] = ["approvedFiles"]
            self.write_fixture(
                root,
                {
                    "LocalTranscriber/Presentation/SetAllowed.swift": "let exempt = AppSettings.shared\n",
                    "LocalTranscriber/Presentation/InlineAllowed.swift": "let exempt = AppSettings.shared\n",
                },
                config=config,
            )

            status, stdout, _ = self.run_checker(root)

            self.assertEqual(status, 0, stdout)

    def test_non_object_source_roots_config_is_configuration_error(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            self.write_fixture(
                root,
                {"LocalTranscriber/Presentation/View.swift": "struct View {}\n"},
            )
            (root / "Config/source-roots.json").write_text("[]", encoding="utf-8")

            status, _, stderr = self.run_checker(root)

            self.assertEqual(status, 2)
            self.assertIn("source-roots config must be a JSON object", stderr)
            self.assertNotIn("Traceback", stderr)

    def test_invalid_rules_shape_is_configuration_error_before_expansion(self):
        for rules in (None, {}, ["not-a-rule"], [{"kind": "forbidden_symbols"}]):
            with self.subTest(rules=rules), tempfile.TemporaryDirectory() as temporary:
                root = Path(temporary)
                config = self.make_config()
                config["rules"] = rules
                self.write_fixture(
                    root,
                    {"LocalTranscriber/Presentation/View.swift": "struct View {}\n"},
                    config=config,
                )

                status, _, stderr = self.run_checker(root)

                self.assertEqual(status, 2, stderr)
                self.assertNotIn("Traceback", stderr)

    def test_unknown_symbol_set_is_configuration_error(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            config = self.make_config()
            config["rules"][1]["symbolSets"] = ["missing"]
            self.write_fixture(
                root,
                {"LocalTranscriber/Presentation/View.swift": "struct View {}\n"},
                config=config,
            )

            status, _, stderr = self.run_checker(root)

            self.assertEqual(status, 2)
            self.assertIn("unknown symbolSets: missing", stderr)

    def test_per_checker_source_roots_are_configuration_error(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            config = self.make_config()
            config["sourceRoots"] = ["LocalTranscriber"]
            self.write_fixture(
                root,
                {"LocalTranscriber/Presentation/View.swift": "struct View {}\n"},
                config=config,
            )

            status, _, stderr = self.run_checker(root)

            self.assertEqual(status, 2)
            self.assertIn("Config/source-roots.json", stderr)

    def test_unapproved_violation_fails_with_remediation_guidance(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            self.write_fixture(
                root,
                {
                    "LocalTranscriber/Presentation/View.swift": (
                        "import SwiftUI\n"
                        "struct View { let manager = FileManager.default }\n"
                    )
                },
            )

            status, stdout, _ = self.run_checker(root)

            self.assertEqual(status, 1)
            self.assertIn("TEST-IMPORTS: SwiftUI", stdout)
            self.assertIn("TEST-SYMBOLS: FileManager", stdout)
            self.assertIn("fix: use the approved boundary", stdout)
            self.assertIn("fix: inject a port", stdout)

    def test_comments_and_string_literals_do_not_count_as_dependencies(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            self.write_fixture(
                root,
                {
                    "LocalTranscriber/Presentation/View.swift": (
                        "// FileManager.default in a comment\n"
                        "/* UserDefaults.standard in a block comment */\n"
                        "let a = \"FileManager and UserDefaults in a string\"\n"
                        "let b = \"\"\"\nFileManager in a multiline string\n\"\"\"\n"
                    )
                },
            )

            status, stdout, _ = self.run_checker(root)

            self.assertEqual(status, 0)
            self.assertIn("0 existing violation occurrence(s)", stdout)

    def test_string_interpolation_is_scanned_as_code(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            self.write_fixture(
                root,
                {
                    "LocalTranscriber/Presentation/View.swift": (
                        "let hidden = \"literal FileManager\"\n"
                        "let real = \"value: \\(FileManager.default)\"\n"
                        "let raw = #\"value: \\#(UserDefaults.standard)\"#\n"
                    )
                },
            )

            status, stdout, _ = self.run_checker(root)

            self.assertEqual(status, 1)
            self.assertIn("View.swift:2: TEST-SYMBOLS: FileManager", stdout)
            self.assertIn("View.swift:3: TEST-SYMBOLS: UserDefaults", stdout)
            self.assertIn("total: 2 unapproved occurrence(s)", stdout)

    def test_exact_generated_baseline_passes(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            self.write_fixture(
                root,
                {
                    "LocalTranscriber/Presentation/View.swift": (
                        "struct View { let manager = FileManager.default }\n"
                    )
                },
            )

            status, _, _ = self.run_checker(root, "--write-baseline")
            self.assertEqual(status, 0)
            status, stdout, _ = self.run_checker(root)

            self.assertEqual(status, 0)
            self.assertIn("1 existing violation occurrence(s)", stdout)

    def test_additional_occurrence_of_baselines_symbol_fails(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            file_name = "LocalTranscriber/Presentation/View.swift"
            self.write_fixture(
                root,
                {file_name: "struct View { let manager = FileManager.default }\n"},
            )
            self.assertEqual(self.run_checker(root, "--write-baseline")[0], 0)
            (root / file_name).write_text(
                "struct View { let manager = FileManager.default }\n"
                "struct OtherView { let manager = FileManager.default }\n",
                encoding="utf-8",
            )

            status, stdout, _ = self.run_checker(root)

            self.assertEqual(status, 1)
            self.assertIn("total: 1 unapproved occurrence(s)", stdout)

    def test_stale_baseline_entry_fails(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            file_name = "LocalTranscriber/Presentation/View.swift"
            self.write_fixture(
                root,
                {file_name: "struct View { let manager = FileManager.default }\n"},
            )
            self.assertEqual(self.run_checker(root, "--write-baseline")[0], 0)
            (root / file_name).write_text("struct View {}\n", encoding="utf-8")

            status, stdout, _ = self.run_checker(root)

            self.assertEqual(status, 1)
            self.assertIn("stale occurrence", stdout)

    def test_singleton_pattern_respects_boundaries_and_exemptions(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            self.write_fixture(
                root,
                {
                    "LocalTranscriber/Presentation/View.swift": (
                        "let hidden = MyAppSettings.shared\n"
                        "let locator = AppSettings.shared\n"
                    ),
                    "LocalTranscriber/Presentation/Allowed.swift": "let exempt = AppSettings.shared\n",
                },
            )

            status, stdout, _ = self.run_checker(root)

            self.assertEqual(status, 1)
            self.assertIn("TEST-SINGLETON: AppSettings.shared", stdout)
            self.assertNotIn("MyAppSettings", stdout)
            self.assertIn("total: 1 unapproved occurrence(s)", stdout)

    def test_unknown_baseline_rule_is_configuration_error(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            self.write_fixture(
                root,
                {"LocalTranscriber/Presentation/View.swift": "struct View {}\n"},
                baseline_entries=[
                    {
                        "rule": "REMOVED-RULE",
                        "file": "LocalTranscriber/Presentation/View.swift",
                        "symbol": "FileManager",
                        "line_hashes": ["abc"],
                    }
                ],
            )

            status, _, stderr = self.run_checker(root)

            self.assertEqual(status, 2)
            self.assertIn("unknown architecture rules", stderr)

    def test_unclassified_swift_file_is_configuration_error(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            self.write_fixture(
                root,
                {"LocalTranscriber/Unclassified.swift": "struct OutsideLayers {}\n"},
            )

            status, _, stderr = self.run_checker(root)

            self.assertEqual(status, 2)
            self.assertIn("not assigned to an architecture layer", stderr)
            self.assertIn("LocalTranscriber/Unclassified.swift", stderr)

    def test_overlapping_layer_paths_are_configuration_error(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            config = self.make_config()
            config["layers"]["services"]["paths"] = ["LocalTranscriber/Presentation/GeneratedServices"]
            self.write_fixture(
                root,
                {"LocalTranscriber/Presentation/View.swift": "struct View {}\n"},
                config=config,
            )

            status, _, stderr = self.run_checker(root)

            self.assertEqual(status, 2)
            self.assertIn("layer paths overlap", stderr)

    def test_unknown_layer_in_rule_is_configuration_error(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            config = self.make_config()
            config["rules"][0]["layers"] = ["presentaton"]
            self.write_fixture(
                root,
                {"LocalTranscriber/Presentation/View.swift": "struct View {}\n"},
                config=config,
            )

            status, _, stderr = self.run_checker(root)

            self.assertEqual(status, 2)
            self.assertIn("unknown layers: presentaton", stderr)

    def test_invalid_pattern_is_configuration_error_without_traceback(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            config = self.make_config()
            config["rules"][2]["patterns"][0]["pattern"] = "["
            self.write_fixture(
                root,
                {"LocalTranscriber/Presentation/View.swift": "struct View {}\n"},
                config=config,
            )

            status, _, stderr = self.run_checker(root)

            self.assertEqual(status, 2)
            self.assertIn("invalid regex", stderr)
            self.assertNotIn("Traceback", stderr)

    def test_attributed_import_is_scanned(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            self.write_fixture(
                root,
                {
                    "LocalTranscriber/Presentation/View.swift": (
                        "@preconcurrency import SwiftUI\n"
                        "@testable import WhisperKit\n"
                    )
                },
            )

            status, stdout, _ = self.run_checker(root)

            self.assertEqual(status, 1)
            self.assertIn("View.swift:1: TEST-IMPORTS: SwiftUI", stdout)
            self.assertIn("View.swift:2: TEST-IMPORTS: WhisperKit", stdout)
            self.assertIn("total: 2 unapproved occurrence(s)", stdout)

    def test_multiline_and_raw_string_scanning_resumes_after_delimiter(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            self.write_fixture(
                root,
                {
                    "LocalTranscriber/Presentation/View.swift": (
                        "let note = \"\"\"\n"
                        "FileManager inside a multiline string\n"
                        "\"\"\"\n"
                        "let manager = FileManager.default\n"
                        "let raw = #\"UserDefaults inside a raw string\"#\n"
                        "let defaults = UserDefaults.standard\n"
                    )
                },
            )

            status, stdout, _ = self.run_checker(root)

            self.assertEqual(status, 1)
            self.assertIn("View.swift:4: TEST-SYMBOLS: FileManager", stdout)
            self.assertIn("View.swift:6: TEST-SYMBOLS: UserDefaults", stdout)
            self.assertIn("total: 2 unapproved occurrence(s)", stdout)

    def test_baseline_allows_whitespace_only_formatting(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            file_name = "LocalTranscriber/Presentation/View.swift"
            self.write_fixture(
                root,
                {file_name: "struct View { let manager = FileManager.default }\n"},
            )
            self.assertEqual(self.run_checker(root, "--write-baseline")[0], 0)
            (root / file_name).write_text(
                "  struct   View { let manager = FileManager.default }\n",
                encoding="utf-8",
            )

            status, stdout, _ = self.run_checker(root)

            self.assertEqual(status, 0)
            self.assertIn("1 existing violation occurrence(s)", stdout)

    def test_changed_baseline_line_reports_uncovered_and_stale(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            file_name = "LocalTranscriber/Presentation/View.swift"
            self.write_fixture(
                root,
                {file_name: "struct View { let manager = FileManager.default }\n"},
            )
            self.assertEqual(self.run_checker(root, "--write-baseline")[0], 0)
            (root / file_name).write_text(
                "struct View { let manager = FileManager() }\n",
                encoding="utf-8",
            )

            status, stdout, _ = self.run_checker(root)

            self.assertEqual(status, 1)
            self.assertIn("total: 1 unapproved occurrence(s)", stdout)
            self.assertIn("total: 1 stale occurrence(s)", stdout)

    def test_write_baseline_preserves_existing_reason(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            self.write_fixture(
                root,
                {"LocalTranscriber/Presentation/View.swift": "struct View { let manager = FileManager.default }\n"},
            )
            self.assertEqual(self.run_checker(root, "--write-baseline")[0], 0)
            baseline_path = root / "Config/architecture-baseline.json"
            baseline = json.loads(baseline_path.read_text(encoding="utf-8"))
            baseline["entries"][0]["reason"] = "Legacy composition root migration is still in progress."
            baseline_path.write_text(json.dumps(baseline), encoding="utf-8")

            self.assertEqual(self.run_checker(root, "--write-baseline")[0], 0)

            rewritten = json.loads(baseline_path.read_text(encoding="utf-8"))
            self.assertEqual(
                rewritten["entries"][0]["reason"],
                "Legacy composition root migration is still in progress.",
            )

    def test_at_prefixed_symbol_is_detected(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            config = self.make_config()
            config["rules"].append({
                "id": "TEST-UNCHECKED",
                "layers": ["services"],
                "kind": "forbidden_symbols",
                "symbols": ["@unchecked Sendable"],
                "message": "unchecked sendable is restricted",
                "fix": "protect state instead",
            })
            self.write_fixture(
                root,
                {
                    "LocalTranscriber/Services/Thing.swift": (
                        "final class Thing: @unchecked Sendable {\n"
                    )
                },
                config=config,
            )
            status, stdout, _stderr = self.run_checker(root)
            self.assertNotEqual(status, 0)
            self.assertIn("TEST-UNCHECKED", stdout)
            self.assertIn("@unchecked Sendable", stdout)

    def test_dotted_symbol_is_detected_but_not_longer_words(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            config = self.make_config()
            config["rules"].append({
                "id": "TEST-SLEEP",
                "layers": ["services"],
                "kind": "forbidden_symbols",
                "symbols": ["Task.sleep"],
                "message": "sleep is restricted",
                "fix": "inject a clock",
            })
            self.write_fixture(
                root,
                {
                    "LocalTranscriber/Services/Bad.swift": (
                        "func f() async throws {\n"
                        "    try await Task.sleep(nanoseconds: 1)\n"
                        "}\n"
                    ),
                    "LocalTranscriber/Services/Good.swift": (
                        "func g() async throws {\n"
                        "    try await myTask.sleepAndWake(nanoseconds: 1)\n"
                        "}\n"
                    ),
                },
                config=config,
            )
            status, stdout, _stderr = self.run_checker(root)
            self.assertNotEqual(status, 0)
            self.assertIn("TEST-SLEEP", stdout)
            self.assertIn("Bad.swift", stdout)
            self.assertNotIn("Good.swift", stdout)


    def test_exempt_marker_suppresses_violation_on_that_line(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            config = self.make_config()
            config["rules"].append({
                "id": "TEST-SLEEP",
                "layers": ["services"],
                "kind": "forbidden_symbols",
                "symbols": ["Task.sleep"],
                "message": "no direct sleep",
                "fix": "use clock",
            })
            self.write_fixture(
                root,
                {
                    "LocalTranscriber/Services/Clock.swift": (
                        "func f() async throws {\n"
                        "    try await Task.sleep(nanoseconds: 1) // architecture-exempt: TEST-SLEEP — containment point\n"
                        "}\n"
                    ),
                },
                config=config,
            )
            status, stdout, _stderr = self.run_checker(root)
            self.assertEqual(status, 0, stdout)

    def test_exempt_marker_on_preceding_line_suppresses_violation(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            config = self.make_config()
            config["rules"].append({
                "id": "TEST-SLEEP",
                "layers": ["services"],
                "kind": "forbidden_symbols",
                "symbols": ["Task.sleep"],
                "message": "no direct sleep",
                "fix": "use clock",
            })
            self.write_fixture(
                root,
                {
                    "LocalTranscriber/Services/Clock.swift": (
                        "func f() async throws {\n"
                        "    // architecture-exempt: TEST-SLEEP — containment point\n"
                        "    try await Task.sleep(nanoseconds: 1)\n"
                        "}\n"
                    ),
                },
                config=config,
            )
            status, stdout, _stderr = self.run_checker(root)
            self.assertEqual(status, 0, stdout)

    def test_stale_exempt_marker_fails(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            config = self.make_config()
            config["rules"].append({
                "id": "TEST-SLEEP",
                "layers": ["services"],
                "kind": "forbidden_symbols",
                "symbols": ["Task.sleep"],
                "message": "no direct sleep",
                "fix": "use clock",
            })
            self.write_fixture(
                root,
                {
                    "LocalTranscriber/Services/Clock.swift": (
                        "func f() {\n"
                        "    let x = 1 // architecture-exempt: TEST-SLEEP — no violation here anymore\n"
                        "}\n"
                    ),
                },
                config=config,
            )
            status, stdout, stderr = self.run_checker(root)
            self.assertNotEqual(status, 0)
            self.assertIn("no longer match", stderr + stdout)

    def test_exempt_marker_for_other_rule_does_not_suppress(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            config = self.make_config()
            config["rules"].append({
                "id": "TEST-SLEEP",
                "layers": ["services"],
                "kind": "forbidden_symbols",
                "symbols": ["Task.sleep"],
                "message": "no direct sleep",
                "fix": "use clock",
            })
            self.write_fixture(
                root,
                {
                    "LocalTranscriber/Services/Clock.swift": (
                        "func f() async throws {\n"
                        "    try await Task.sleep(nanoseconds: 1) // architecture-exempt: OTHER-RULE — another rule containment\n"
                        "}\n"
                    ),
                },
                config=config,
            )
            status, stdout, stderr = self.run_checker(root)
            # 他ルール向けのマーカーでは抑制されない（違反報告または stale マーカー検出で失敗する）。
            self.assertNotEqual(status, 0)
            self.assertTrue("TEST-SLEEP" in stdout or "no longer match" in stderr, stdout + stderr)

    def test_force_operations_without_whitespace_are_detected(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            config = self.make_config()
            config["rules"].append({
                "id": "TEST-FORCE",
                "layers": ["services"],
                "kind": "forbidden_symbols",
                "symbols": ["try!", "as!"],
                "message": "no force ops",
                "fix": "use try",
            })
            self.write_fixture(
                root,
                {
                    "LocalTranscriber/Services/Bad.swift": (
                        "func f() {\n"
                        "    let x = try!bar()\n"
                        "    let y = z as! Baz\n"
                        "}\n"
                    ),
                },
                config=config,
            )
            status, stdout, _stderr = self.run_checker(root)
            self.assertEqual(status, 1)
            self.assertIn("TEST-FORCE", stdout)

    def test_scan_comments_rule_detects_comment_tokens(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            config = self.make_config()
            config["rules"].append({
                "id": "TEST-COMMENT",
                "layers": ["services"],
                "kind": "forbidden_symbols",
                "symbols": ["TODO"],
                "scan_comments": True,
                "message": "no placeholders",
                "fix": "resolve or link an issue",
            })
            self.write_fixture(
                root,
                {
                    "LocalTranscriber/Services/Bad.swift": (
                        "func f() {\n"
                        "    // TODO: replace this\n"
                        "}\n"
                    ),
                    "LocalTranscriber/Services/Good.swift": (
                        "func g() {\n"
                        "    let todoListCount = 1\n"
                        "}\n"
                    ),
                },
                config=config,
            )
            status, stdout, _stderr = self.run_checker(root)
            self.assertNotEqual(status, 0)
            self.assertIn("TEST-COMMENT", stdout)
            self.assertIn("Bad.swift", stdout)
            self.assertNotIn("Good.swift", stdout)

    def test_non_scan_comments_rules_still_ignore_comment_tokens(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            config = self.make_config()
            config["rules"].append({
                "id": "TEST-NOSCAN",
                "layers": ["services"],
                "kind": "forbidden_symbols",
                "symbols": ["TODO"],
                "message": "no placeholders",
                "fix": "resolve or link an issue",
            })
            self.write_fixture(
                root,
                {
                    "LocalTranscriber/Services/Good.swift": (
                        "func g() {\n"
                        "    // TODO: comment-only token must not fire\n"
                        "}\n"
                    ),
                },
                config=config,
            )
            status, stdout, _stderr = self.run_checker(root)
            self.assertEqual(status, 0, stdout)

    def test_exempt_marker_without_reason_is_rejected(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            config = self.make_config()
            config["rules"].append({
                "id": "TEST-SLEEP",
                "layers": ["services"],
                "kind": "forbidden_symbols",
                "symbols": ["Task.sleep"],
                "message": "no direct sleep",
                "fix": "use clock",
            })
            self.write_fixture(
                root,
                {
                    "LocalTranscriber/Services/Clock.swift": (
                        "func f() async throws {\n"
                        "    try await Task.sleep(nanoseconds: 1) // architecture-exempt: TEST-SLEEP\n"
                        "}\n"
                    ),
                },
                config=config,
            )
            status, _stdout, stderr = self.run_checker(root)
            self.assertEqual(status, 2)
            self.assertIn("must include a justification", stderr)

    def test_comments_only_pattern_ignores_code_and_strings_but_flags_comments(self):
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            config = self.make_config()
            config["rules"].append({
                "id": "TEST-EXCUSE",
                "layers": ["services"],
                "kind": "forbidden_patterns",
                "comments_only": True,
                "case_insensitive": True,
                "patterns": [
                    {"name": "excuse", "pattern": r"\bworkaround\b|とりあえず"}
                ],
                "message": "no excuse comments",
                "fix": "fix root cause",
            })
            self.write_fixture(
                root,
                {
                    "LocalTranscriber/Services/Good.swift": (
                        "struct Good {\n"
                        "    let workaroundCount = 1\n"
                        "    let label = \"とりあえず\"\n"
                        "}\n"
                    ),
                    "LocalTranscriber/Services/Bad.swift": (
                        "struct Bad {\n"
                        "    // Workaround for flaky state\n"
                        "    /* とりあえず無視 */\n"
                        "    let ok = true\n"
                        "}\n"
                    ),
                },
                config=config,
            )
            status, stdout, _stderr = self.run_checker(root)
            self.assertEqual(status, 1)
            self.assertIn("Bad.swift:2: TEST-EXCUSE: excuse", stdout)
            self.assertIn("Bad.swift:3: TEST-EXCUSE: excuse", stdout)
            self.assertNotIn("Good.swift", stdout)


class RepositoryExceptionPolicyTests(unittest.TestCase):
    """リポジトリ実設定の例外ポリシーが、空の baseline と exempt マーカー運用に一致することを検証する。"""

    REPOSITORY_ROOT = MODULE_PATH.parent.parent
    write_fixture = ArchitectureCheckerTests.write_fixture
    run_checker = ArchitectureCheckerTests.run_checker

    def repository_config(self):
        return json.loads(
            (self.REPOSITORY_ROOT / "Config/architecture.json").read_text(encoding="utf-8")
        )

    def run_force_try_fixture(self, marker):
        source = (
            "import Foundation\n"
            "\n"
            "enum TimestampPattern {\n"
            + marker
            + '    static let regex = try! NSRegularExpression(pattern: "^[0-9]+:[0-9]+$")\n'
            "}\n"
        )
        with tempfile.TemporaryDirectory() as temporary:
            root = Path(temporary)
            self.write_fixture(
                root,
                {"LocalTranscriber/Services/TimestampPattern.swift": source},
                config=self.repository_config(),
            )
            return self.run_checker(root)

    def test_repository_baseline_stays_empty(self):
        baseline = json.loads(
            (self.REPOSITORY_ROOT / "Config/architecture-baseline.json").read_text(encoding="utf-8")
        )
        self.assertEqual(baseline, {"version": 1, "entries": []})

    def test_force_try_fix_guides_to_exempt_marker_instead_of_baseline(self):
        rule = next(
            rule for rule in self.repository_config()["rules"] if rule["id"] == "ARCH-CONC-004"
        )
        self.assertIn("try!", rule["symbols"])
        self.assertIn("architecture-exempt: ARCH-CONC-004", rule["fix"])
        self.assertNotRegex(rule["fix"], r"(?i)(?:stay|keep|remain|add)\w*\s+(?:it\s+)?in\s+the\s+baseline")

    def test_documented_force_try_exemption_passes_with_empty_baseline(self):
        marker = (
            "    // architecture-exempt: ARCH-CONC-004 — コンパイル時定数の正規表現で、"
            "失敗はプログラミングエラーに限られる\n"
        )
        status, stdout, stderr = self.run_force_try_fixture(marker)
        self.assertEqual(status, 0, stdout + stderr)

        # マーカーが無ければ baseline が空なので違反として報告される。
        status, stdout, _stderr = self.run_force_try_fixture("")
        self.assertEqual(status, 1)
        self.assertIn("ARCH-CONC-004", stdout)
        self.assertIn("architecture-exempt: ARCH-CONC-004", stdout)


if __name__ == "__main__":
    unittest.main()
