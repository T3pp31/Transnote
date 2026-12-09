#!/usr/bin/env python3
"""project.pbxproj が generator と同期しているかを、作業ツリーを変更せずに検査する。

生成結果を一時的に書き出して diff を取り、必ず元の内容へ復元する。
再実行しても結果が変わらない冪等な検証にするための構成。
"""

import difflib
import subprocess
import sys
from pathlib import Path

def main(argv=None) -> int:
    import argparse

    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parent.parent)
    parser.add_argument(
        "--generator",
        default="python3 scripts/generate_xcodeproj.py",
        help="project.pbxproj を再生成するコマンド（スペース区切り）",
    )
    args = parser.parse_args(argv)
    root = args.root
    project = root / "LocalTranscriber.xcodeproj/project.pbxproj"

    original = project.read_text(encoding="utf-8")
    regenerated = None
    try:
        result = subprocess.run(
            args.generator.split(),
            cwd=root,
            capture_output=True,
            text=True,
        )
        if result.returncode != 0:
            print(f"FAIL: generator exited with {result.returncode}: {result.stderr.strip()[:200]}", file=sys.stderr)
            return 2
        regenerated = project.read_text(encoding="utf-8")
    finally:
        project.write_text(original, encoding="utf-8")

    assert regenerated is not None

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
