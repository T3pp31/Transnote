#!/usr/bin/env python3
"""Application/*Reducer.swift からユーザー・エージェント視点の Mermaid State Chart を生成・検証する。

使い方:
  python3 scripts/generate-state-chart.py          docs/state-chart.md を生成
  python3 scripts/generate-state-chart.py --check  docs/state-chart.md が最新か検証（ドリフト検知）
"""

import argparse
import re
import sys
from pathlib import Path

ROOT = Path(__file__).resolve().parent.parent
REDUCER_ORDER = [
    ("WorkflowReducer", "LocalTranscriber/Application/WorkflowReducer.swift"),
    ("DocumentReducer", "LocalTranscriber/Application/DocumentReducer.swift"),
    ("PlaybackReducer", "LocalTranscriber/Application/PlaybackReducer.swift"),
    ("FeedbackReducer", "LocalTranscriber/Application/FeedbackReducer.swift"),
]


def extract_enum_cases(source: str, enum_name: str) -> list[str]:
    match = re.search(rf"\benum\s+{re.escape(enum_name)}\b[^{{]*\{{", source)
    if not match:
        raise ValueError(f"enum {enum_name} not found")
    start = match.end()
    depth = 1
    cursor = start
    while cursor < len(source) and depth > 0:
        if source[cursor] == "{":
            depth += 1
        elif source[cursor] == "}":
            depth -= 1
        cursor += 1
    body = source[start : cursor - 1]
    return re.findall(r"^\s*case\s+([A-Za-z_][A-Za-z0-9_]*)", body, re.MULTILINE)


def parse_reducers(root: Path) -> dict[str, dict[str, list[str]]]:
    parsed = {}
    for reducer_name, rel_path in REDUCER_ORDER:
        source = (root / rel_path).read_text(encoding="utf-8")
        prefix = reducer_name.removesuffix("Reducer")
        events = extract_enum_cases(source, f"{prefix}Event")
        effects = extract_enum_cases(source, f"{prefix}Effect")
        extra = {}
        if reducer_name == "WorkflowReducer":
            extra["kinds"] = extract_enum_cases(source, "WorkflowOperationKind")
        parsed[reducer_name] = {
            "path": rel_path,
            "events": events,
            "effects": effects,
            **extra,
        }
    return parsed


def render_state_chart(root: Path) -> str:
    data = parse_reducers(root)
    workflow_kinds = ", ".join(data["WorkflowReducer"]["kinds"])

    lines = [
        "<!-- GENERATED FILE: DO NOT EDIT MANUALLY. Run `python3 scripts/generate-state-chart.py` -->",
        "# アプリケーション状態遷移図（State Chart）",
        "",
        "`LocalTranscriber/Application/*Reducer.swift` から自動生成された直交 4 状態の遷移仕様です。",
        "Reducer の Event / Effect を変更した場合は `python3 scripts/generate-state-chart.py` を実行して同期してください（`scripts/agent-verify --fast` がドリフトを検知します）。",
        "",
        "## 1. WorkflowReducer（排他制御・進行中操作）",
        "",
        f"- 対象操作種別（`WorkflowOperationKind`）: `{workflow_kinds}`",
        f"- Event: {', '.join(f'`{e}`' for e in data['WorkflowReducer']['events'])}",
        f"- Effect: {', '.join(f'`{e}`' for e in data['WorkflowReducer']['effects'])}",
        "",
        "```mermaid",
        "stateDiagram-v2",
        "    [*] --> Idle",
        "    Idle --> Active : start(kind, id) / started",
        "    Active --> Active : start(kind, id) / rejectedBusy(active)",
        "    Active --> Idle : finish(matching kind, id) / finished",
        "    Active --> Active : finish(mismatched) / ignored",
        "    Active --> Idle : cancel(matching kind, id) / cancelled",
        "    Idle --> Idle : finish or cancel / ignored",
        "```",
        "",
        "## 2. DocumentReducer（文字起こし本文・セグメント同期）",
        "",
        f"- Event: {', '.join(f'`{e}`' for e in data['DocumentReducer']['events'])}",
        f"- Effect: {', '.join(f'`{e}`' for e in data['DocumentReducer']['effects'])}",
        "",
        "```mermaid",
        "stateDiagram-v2",
        "    [*] --> Empty",
        "    Empty --> Empty : setPartialTranscriptText",
        "    Empty --> Loaded : completeTranscription / restore",
        "    Loaded --> SegmentDraft : updateSegmentText(id, text)",
        "    SegmentDraft --> SegmentDraft : updateSegmentText(same id)",
        "    SegmentDraft --> Loaded : updateFullText / commitExport / completeTranscription / restore",
        "    Loaded --> Empty : prepareTranscription / resetForNewContent",
        "    SegmentDraft --> Empty : prepareTranscription / resetForNewContent",
        "```",
        "",
        "## 3. PlaybackReducer（音声再生・一時停止）",
        "",
        f"- Event: {', '.join(f'`{e}`' for e in data['PlaybackReducer']['events'])}",
        f"- Effect: {', '.join(f'`{e}`' for e in data['PlaybackReducer']['effects'])}",
        "",
        "```mermaid",
        "stateDiagram-v2",
        "    [*] --> Stopped",
        "    Stopped --> Playing : start(segmentID, positionText)",
        "    Playing --> Paused : pause",
        "    Paused --> Playing : resume",
        "    Playing --> Stopped : finish(matching segmentID) / stop",
        "    Paused --> Stopped : stop / finish(matching segmentID)",
        "```",
        "",
        "## 4. FeedbackReducer（エラー・トースト表示）",
        "",
        f"- Event: {', '.join(f'`{e}`' for e in data['FeedbackReducer']['events'])}",
        f"- Effect: {', '.join(f'`{e}`' for e in data['FeedbackReducer']['effects'])}",
        "",
        "```mermaid",
        "stateDiagram-v2",
        "    [*] --> NoError",
        "    NoError --> InlineError : presentInline(title, message, canRetry)",
        "    NoError --> CriticalError : presentCritical(title, message)",
        "    InlineError --> CriticalError : presentCritical (clears inline)",
        "    CriticalError --> InlineError : presentInline (clears critical)",
        "    InlineError --> NoError : dismissInline / clearErrors",
        "    CriticalError --> NoError : dismissCritical / clearErrors",
        "```",
        "",
    ]
    return "\n".join(lines)


def main(argv=None) -> int:
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument("--root", type=Path, default=ROOT)
    parser.add_argument("--check", action="store_true", help="docs/state-chart.md が最新と一致するか検証")
    args = parser.parse_args(argv)
    root = args.root.resolve()
    target = root / "docs/state-chart.md"

    try:
        expected = render_state_chart(root)
    except (OSError, ValueError) as error:
        print(f"FAIL: state chart generation failed: {error}", file=sys.stderr)
        return 2

    if args.check:
        if not target.exists():
            print(f"FAIL: {target} does not exist. Run python3 scripts/generate-state-chart.py", file=sys.stderr)
            return 1
        actual = target.read_text(encoding="utf-8")
        if actual != expected:
            print(
                "FAIL: docs/state-chart.md is out of date with Application/*Reducer.swift. "
                "Run python3 scripts/generate-state-chart.py and commit the update.",
                file=sys.stderr,
            )
            return 1
        print("OK: docs/state-chart.md is in sync with Application/*Reducer.swift")
        return 0

    target.parent.mkdir(parents=True, exist_ok=True)
    target.write_text(expected, encoding="utf-8")
    print(f"Generated {target}")
    return 0


if __name__ == "__main__":
    sys.exit(main())
