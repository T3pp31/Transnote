#!/usr/bin/env python3
"""AccessibilityID・UI テスト用識別子・fixture 契約の同期を検査する。"""

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent


def extract_enum_block(source: str, enum_name: str) -> str:
    match = re.search(rf"\benum\s+{re.escape(enum_name)}\b[^{{]*{{", source)
    if not match:
        raise ValueError(f"enum {enum_name} が見つかりません")
    start = match.end() - 1
    depth = 0
    for index in range(start, len(source)):
        char = source[index]
        if char == "{":
            depth += 1
        elif char == "}":
            depth -= 1
            if depth == 0:
                return source[start + 1 : index]
    raise ValueError(f"enum {enum_name} の終端が見つかりません")


def static_string_values(block: str) -> dict[str, str]:
    return dict(re.findall(r"static\s+let\s+(\w+)\s*=\s*\"((?:\\.|[^\"])*)\"", block))


def compare_maps(label: str, expected: dict[str, str], actual: dict[str, str]) -> list[str]:
    errors = []
    missing = sorted(expected.keys() - actual.keys())
    extra = sorted(actual.keys() - expected.keys())
    mismatched = sorted(key for key in expected.keys() & actual.keys() if expected[key] != actual[key])
    if missing:
        errors.append(f"{label}: UI テスト側に不足: {', '.join(missing)}")
    if extra:
        errors.append(f"{label}: UI テスト側に余分な定義: {', '.join(extra)}")
    for key in mismatched:
        errors.append(f"{label}.{key}: アプリ側 '{expected[key]}' / UI テスト側 '{actual[key]}'")
    return errors


def scenario_cases(block: str) -> dict[str, str]:
    values = {}
    for name, raw_value in re.findall(r"\bcase\s+(\w+)(?:\s*=\s*\"([^\"]+)\")?", block):
        values[name] = raw_value or name
    return values


def fixture_segments(harness_source: str) -> list[str]:
    match = re.search(r"static\s+let\s+fixtureSegmentsText\s*=\s*\[(.*?)\]", harness_source, re.DOTALL)
    if not match:
        raise ValueError("fixtureSegmentsText が見つかりません")
    return re.findall(r"\"((?:\\.|[^\"])*)\"", match.group(1))


def check(root: Path) -> list[str]:
    accessibility_path = root / "LocalTranscriber/Presentation/AccessibilityID.swift"
    support_path = root / "LocalTranscriberUITests/UITestSupport.swift"
    harness_path = root / "LocalTranscriber/UITestHarness.swift"
    try:
        accessibility_source = accessibility_path.read_text()
        support_source = support_path.read_text()
        harness_source = harness_path.read_text()
    except OSError as error:
        return [f"UI テスト契約ファイルを読めません: {error}"]

    errors = []
    try:
        app_ids = static_string_values(extract_enum_block(accessibility_source, "AccessibilityID"))
        ui_ids = static_string_values(extract_enum_block(support_source, "UITestID"))
        errors += compare_maps("AccessibilityID", app_ids, ui_ids)

        segment_row_pattern = "transcript.segmentRow.\\(index)"
        if segment_row_pattern not in accessibility_source:
            errors.append("AccessibilityID.segmentRow の生成パターンが見つかりません")
        if segment_row_pattern not in support_source:
            errors.append("UITestID.segmentRow の生成パターンが見つかりません")

        history_restore_pattern = "history.restoreButton.\\(index)"
        if history_restore_pattern not in accessibility_source:
            errors.append("AccessibilityID.historyRestoreButton の生成パターンが見つかりません")
        if history_restore_pattern not in support_source:
            errors.append("UITestID.historyRestoreButton の生成パターンが見つかりません")

        app_scenarios = scenario_cases(extract_enum_block(harness_source, "Scenario"))
        ui_scenarios = static_string_values(extract_enum_block(support_source, "UITestScenarioName"))
        errors += compare_maps("UITestScenarioName", app_scenarios, ui_scenarios)

        harness_segments = fixture_segments(harness_source)
        fixture_block = extract_enum_block(support_source, "UITestFixtureText")
        fixture_values = static_string_values(fixture_block)
        ui_segments = [
            fixture_values.get("firstSegment"),
            fixture_values.get("secondSegment"),
            fixture_values.get("thirdSegment"),
        ]
        if harness_segments != ui_segments:
            errors.append("UITestFixtureText の 3 セグメントが UITestFakeTranscriber.fixtureSegmentsText と一致しません")

        audio_file_name = fixture_values.get("audioFileName")
        if not audio_file_name or f'"{audio_file_name}"' not in harness_source:
            errors.append("UITestFixtureText.audioFileName が UITestHarness の fixture ファイル名と一致しません")
    except ValueError as error:
        errors.append(str(error))
    return errors


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=ROOT)
    args = parser.parse_args(argv)

    errors = check(args.root.resolve())
    if errors:
        for error in errors:
            print(f"FAIL {error}")
        return 1
    print("PASS ui-test-contract")
    return 0


if __name__ == "__main__":
    sys.exit(main())
