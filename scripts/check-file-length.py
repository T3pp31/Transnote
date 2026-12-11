#!/usr/bin/env python3
"""Check Swift file lengths against Config/file-length.json.

Files over maxLines are violations unless exactly covered by
Config/file-length-baseline.json. A baseline entry approves a specific
line count ceiling per file: growth beyond the approved count is a new
violation, and entries for files back under the threshold are stale and
must be removed. Regenerate entries with --write-baseline after an
intentional, reviewed change.
"""

import argparse
import json
import sys
from pathlib import Path

from source_roots import load_source_roots


def load_json(path, description):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        raise ValueError(f"{description} not found: {path}")
    except json.JSONDecodeError as error:
        raise ValueError(f"{description} is not valid JSON: {error}")


def validate_config(config):
    if not isinstance(config.get("maxLines"), int) or config["maxLines"] <= 0:
        raise ValueError("file-length config requires a positive integer 'maxLines'")
    if "sourceRoots" in config:
        raise ValueError("file-length config source roots must be defined only in Config/source-roots.json")


def count_lines(path):
    text = path.read_text(encoding="utf-8")
    if not text:
        return 0
    return text.count("\n") + (0 if text.endswith("\n") else 1)


def measure_files(root, config, source_roots):
    measured = {}
    for source_root in source_roots:
        base = root / source_root
        if not base.is_dir():
            continue
        for path in sorted(base.rglob("*.swift")):
            relative = path.relative_to(root).as_posix()
            measured[relative] = count_lines(path)
    return measured


def load_baseline(path):
    if not path.exists():
        return {}, {}
    payload = load_json(path, "file-length baseline")
    entries = payload.get("entries")
    if not isinstance(entries, list):
        raise ValueError("file-length baseline requires an 'entries' list")
    approved = {}
    reasons = {}
    for entry in entries:
        file = entry.get("file")
        lines = entry.get("lines")
        if not isinstance(file, str) or not isinstance(lines, int) or lines <= 0:
            raise ValueError("file-length baseline entries require 'file' (string) and 'lines' (positive int)")
        if file in approved:
            raise ValueError(f"file-length baseline contains duplicate entry for {file}")
        approved[file] = lines
        reasons[file] = entry.get("reason", "")
    return approved, reasons


def write_baseline(path, violations, existing_reasons):
    entries = []
    for file in sorted(violations):
        entries.append(
            {
                "file": file,
                "lines": violations[file],
                "reason": existing_reasons.get(file)
                or "Existing oversized file accepted temporarily during the file split migration.",
            }
        )
    payload = {"version": 1, "entries": entries}
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(payload, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def compare_with_baseline(measured, baseline, max_lines):
    over_threshold = {file: lines for file, lines in measured.items() if lines > max_lines}

    uncovered = {}
    for file, lines in sorted(over_threshold.items()):
        approved = baseline.get(file)
        if approved is None or lines > approved:
            uncovered[file] = (lines, approved)

    stale = []
    for file, approved in sorted(baseline.items()):
        current = measured.get(file)
        if current is None or current <= max_lines:
            stale.append((file, approved, current))
    return over_threshold, uncovered, stale


def print_uncovered(uncovered, max_lines):
    print("File length violations without baseline approval:")
    for file, (lines, approved) in sorted(uncovered.items()):
        if approved is None:
            print(f"  {file}: {lines} lines (limit {max_lines})")
        else:
            print(f"  {file}: {lines} lines grew beyond approved baseline of {approved}")
    print(f"  total: {len(uncovered)} unapproved file(s)")
    print("  why: oversized files hide responsibilities and resist review. Split types or extensions by feature.")
    print("  fix: split the file, or regenerate the baseline with --write-baseline only after a reviewed decision.")


def print_stale(stale, reasons, max_lines):
    print("File length baseline contains entries that are no longer needed:")
    for file, approved, current in stale:
        if current is None:
            print(f"  {file}: file no longer exists (approved {approved})")
        else:
            print(f"  {file}: {current} lines is now within limit {max_lines} (approved {approved})")
        reason = reasons.get(file)
        if reason:
            print(f"    accepted reason: {reason}")
    print(f"  total: {len(stale)} stale entry(ies)")
    print("  fix: remove the stale entries or regenerate with --write-baseline.")


def parse_args(argv):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--root",
        type=Path,
        default=Path(__file__).resolve().parent.parent,
        help="repository root",
    )
    parser.add_argument("--config", type=Path, default=Path("Config/file-length.json"))
    parser.add_argument("--baseline", type=Path, default=Path("Config/file-length-baseline.json"))
    parser.add_argument("--write-baseline", action="store_true", help="rewrite the baseline from current violations")
    return parser.parse_args(argv)


def main(argv=None):
    args = parse_args(argv or sys.argv[1:])
    root = args.root.resolve()
    config_path = args.config if args.config.is_absolute() else root / args.config
    baseline_path = args.baseline if args.baseline.is_absolute() else root / args.baseline

    try:
        config = load_json(config_path, "file-length config")
        validate_config(config)
        source_roots = load_source_roots(root)
        measured = measure_files(root, config, source_roots)
        max_lines = config["maxLines"]
        over_threshold = {f: l for f, l in measured.items() if l > max_lines}

        if args.write_baseline:
            _, existing_reasons = load_baseline(baseline_path)
            write_baseline(baseline_path, over_threshold, existing_reasons)
            print(f"Wrote {len(over_threshold)} file-length baseline entrie(s) to {baseline_path}")
            return 0

        baseline, reasons = load_baseline(baseline_path)
        _, uncovered, stale = compare_with_baseline(measured, baseline, max_lines)

        failed = False
        if uncovered:
            print_uncovered(uncovered, max_lines)
            failed = True
        if stale:
            if uncovered:
                print()
            print_stale(stale, reasons, max_lines)
            failed = True
        if failed:
            return 1

        print(
            f"OK: file lengths checked; {len(measured)} Swift file(s) within limit {max_lines}"
            f" or exactly covered by baseline ({len(over_threshold)} over-threshold)"
        )
        return 0
    except ValueError as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
