#!/usr/bin/env python3
"""check-xcodeproj-sync.py の回帰テスト。"""

import subprocess
import sys
import tempfile
import unittest
from pathlib import Path

CHECKER = Path(__file__).with_name("check-xcodeproj-sync.py").resolve()

ORIGINAL = "// original pbxproj content\n"


def run_checker(root, generator):
    return subprocess.run(
        [sys.executable, str(CHECKER), "--root", str(root), "--generator", generator],
        capture_output=True,
        text=True,
        check=False,
    )


class CheckXcodeprojSyncTests(unittest.TestCase):
    def write_fixture(self, root, generator_script):
        root = Path(root)
        project = root / "LocalTranscriber.xcodeproj"
        project.mkdir(parents=True)
        (project / "project.pbxproj").write_text(ORIGINAL, encoding="utf-8")
        script = root / "fake_generator.py"
        script.write_text(generator_script, encoding="utf-8")
        return script

    def test_in_sync_exits_zero(self):
        with tempfile.TemporaryDirectory() as work:
            script = self.write_fixture(
                work,
                "# generator writes identical content\n",
            )
            result = run_checker(work, f"{sys.executable} {script}")
            self.assertEqual(result.returncode, 0, result.stdout + result.stderr)
            self.assertIn("in sync", result.stdout)

    def test_out_of_sync_exits_one_and_restores(self):
        with tempfile.TemporaryDirectory() as work:
            script = self.write_fixture(
                work,
                "from pathlib import Path\n"
                "p = Path('LocalTranscriber.xcodeproj/project.pbxproj')\n"
                "p.write_text('// regenerated different content\\n')\n",
            )
            result = run_checker(work, f"{sys.executable} {script}")
            self.assertEqual(result.returncode, 1)
            self.assertIn("OUT OF SYNC", result.stdout)
            # 作業ツリーは必ず復元されること
            restored = (Path(work) / "LocalTranscriber.xcodeproj/project.pbxproj").read_text()
            self.assertEqual(restored, ORIGINAL)

    def test_generator_failure_exits_nonzero_and_restores(self):
        with tempfile.TemporaryDirectory() as work:
            script = self.write_fixture(
                work,
                "import sys\n"
                "from pathlib import Path\n"
                "p = Path('LocalTranscriber.xcodeproj/project.pbxproj')\n"
                "p.write_text('// partial write before crash\\n')\n"
                "sys.exit(3)\n",
            )
            result = run_checker(work, f"{sys.executable} {script}")
            self.assertEqual(result.returncode, 2)
            self.assertIn("generator exited", result.stderr)
            restored = (Path(work) / "LocalTranscriber.xcodeproj/project.pbxproj").read_text()
            self.assertEqual(restored, ORIGINAL)


if __name__ == "__main__":
    unittest.main()
