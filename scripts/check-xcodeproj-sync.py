#!/usr/bin/env python3
"""project.pbxproj が generator と同期しているかを、作業ツリーを変更せずに検査する。

生成結果を一時的に書き出して diff を取り、必ず元の内容へ復元する。
再実行しても結果が変わらない冪等な検証にするための構成。
"""

import difflib
import subprocess
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
PROJECT = ROOT / "LocalTranscriber.xcodeproj/project.pbxproj"


def main() -> int:
    original = PROJECT.read_text(encoding="utf-8")
    try:
        subprocess.run(
            ["python3", "scripts/generate_xcodeproj.py"],
            cwd=ROOT,
            check=True,
            capture_output=True,
        )
        regenerated = PROJECT.read_text(encoding="utf-8")
    finally:
        PROJECT.write_text(original, encoding="utf-8")

    if regenerated == original:
        print("OK: project.pbxproj is in sync with generate_xcodeproj.py")
        return 0

    diff = difflib.unified_diff(
        original.splitlines(),
        regenerated.splitlines(),
        fromfile="project.pbxproj (current)",
        tofile="project.pbxproj (regenerated)",
        lineterm="",
    )
    print("OUT OF SYNC: project.pbxproj differs from generator output")
    for line in list(diff)[:60]:
        print(f"  {line}")
    print("fix: python3 scripts/generate_xcodeproj.py を実行して差分をコミットする")
    return 1


if __name__ == "__main__":
    sys.exit(main())
