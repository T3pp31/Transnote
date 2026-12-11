#!/usr/bin/env python3
"""scripts/generate-state-chart.py の生成・ドリフト検知回帰テスト。"""

import shutil
import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
SCRIPT = ROOT / "scripts/generate-state-chart.py"


class StateChartTests(unittest.TestCase):
    def copy_reducers(self, target_root: Path):
        app_dir = target_root / "LocalTranscriber/Application"
        app_dir.mkdir(parents=True, exist_ok=True)
        for name in (
            "WorkflowReducer.swift",
            "DocumentReducer.swift",
            "PlaybackReducer.swift",
            "FeedbackReducer.swift",
        ):
            shutil.copy2(ROOT / "LocalTranscriber/Application" / name, app_dir / name)

    def run_generator(self, root: Path, *extra_args: str):
        return subprocess.run(
            [sys.executable, str(SCRIPT), "--root", str(root), *extra_args],
            capture_output=True,
            text=True,
            check=False,
        )

    def test_generate_and_check_succeeds(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            self.copy_reducers(root)
            gen = self.run_generator(root)
            self.assertEqual(gen.returncode, 0, gen.stderr)
            chart = (root / "docs/state-chart.md").read_text(encoding="utf-8")
            self.assertIn("stateDiagram-v2", chart)
            self.assertIn("WorkflowReducer", chart)

            check = self.run_generator(root, "--check")
            self.assertEqual(check.returncode, 0, check.stderr)

    def test_drift_in_reducer_fails_check(self):
        with tempfile.TemporaryDirectory() as work:
            root = Path(work)
            self.copy_reducers(root)
            self.assertEqual(self.run_generator(root).returncode, 0)

            wf = root / "LocalTranscriber/Application/WorkflowReducer.swift"
            wf.write_text(
                wf.read_text(encoding="utf-8").replace(
                    "case cancel(kind: WorkflowOperationKind, id: UUID)",
                    "case cancel(kind: WorkflowOperationKind, id: UUID)\n    case resetAll",
                ),
                encoding="utf-8",
            )
            check = self.run_generator(root, "--check")
            self.assertEqual(check.returncode, 1)
            self.assertIn("out of date", check.stderr)


if __name__ == "__main__":
    unittest.main()
