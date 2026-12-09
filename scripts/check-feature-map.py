#!/usr/bin/env python3
"""docs/feature-map.yml の構造と検証参照の整合性を検査する。"""

import argparse
import re
import sys
from pathlib import Path


def _strip_inline_comment(raw: str) -> str:
    in_single = False
    in_double = False
    for index, ch in enumerate(raw):
        if ch == "'" and not in_double:
            in_single = not in_single
        elif ch == '"' and not in_single:
            in_double = not in_double
        elif ch == "#" and not in_single and not in_double:
            if index == 0 or raw[index - 1].isspace():
                return raw[:index].rstrip()
    return raw.rstrip()


def _parse_scalar(raw: str):
    value = raw.strip()
    if value in ("", "null", "~", "Null", "NULL"):
        return None
    if value == "{}":
        return {}
    if value == "[]":
        return []
    if value.startswith("[") and value.endswith("]"):
        inner = value[1:-1].strip()
        if not inner:
            return []
        return [_parse_scalar(part) for part in inner.split(",")]
    if (value.startswith('"') and value.endswith('"')) or (
        value.startswith("'") and value.endswith("'")
    ):
        return value[1:-1]
    if re.fullmatch(r"-?\d+", value):
        return int(value)
    if value in ("true", "True"):
        return True
    if value in ("false", "False"):
        return False
    return value


def _split_key_value(content: str):
    if ":" not in content:
        raise ValueError(f"Expected 'key: value' mapping entry, got: {content!r}")
    key, rest = content.split(":", 1)
    return key.strip(), rest.strip()


def parse_feature_map_yaml(text: str):
    """Parse the restricted YAML subset used by docs/feature-map.yml without third-party dependencies."""
    lines = []
    for line_no, raw_line in enumerate(text.splitlines(), start=1):
        cleaned = _strip_inline_comment(raw_line)
        if not cleaned.strip():
            continue
        indent = len(cleaned) - len(cleaned.lstrip(" "))
        lines.append((line_no, indent, cleaned.lstrip(" ")))

    if not lines:
        return None

    def parse_block(index: int, min_indent: int):
        _, first_indent, first_text = lines[index]
        if first_text.startswith("- ") or first_text == "-":
            return parse_list(index, first_indent)
        return parse_mapping(index, first_indent)

    def parse_list(index: int, list_indent: int):
        items = []
        while index < len(lines):
            line_no, indent, text = lines[index]
            if indent < list_indent:
                break
            if indent != list_indent or not (text.startswith("- ") or text == "-"):
                break
            rest = text[1:].strip()
            index += 1
            if not rest:
                if index < len(lines) and lines[index][1] > list_indent:
                    item, index = parse_block(index, lines[index][1])
                    items.append(item)
                else:
                    items.append(None)
            elif ":" in rest and not (rest.startswith('"') or rest.startswith("'") or rest.startswith("[")):
                key, val_str = _split_key_value(rest)
                entry = {}
                if val_str:
                    entry[key] = _parse_scalar(val_str)
                elif index < len(lines) and lines[index][1] > list_indent + 2:
                    entry[key], index = parse_block(index, lines[index][1])
                else:
                    entry[key] = None
                if index < len(lines) and lines[index][1] > list_indent:
                    extra, index = parse_mapping(index, lines[index][1])
                    entry.update(extra)
                items.append(entry)
            else:
                items.append(_parse_scalar(rest))
        return items, index

    def parse_mapping(index: int, map_indent: int):
        mapping = {}
        while index < len(lines):
            line_no, indent, text = lines[index]
            if indent < map_indent:
                break
            if indent != map_indent:
                raise ValueError(f"Line {line_no}: unexpected indentation {indent} (expected {map_indent})")
            if text.startswith("- ") or text == "-":
                break
            key, val_str = _split_key_value(text)
            index += 1
            if val_str:
                mapping[key] = _parse_scalar(val_str)
            elif index < len(lines) and lines[index][1] > map_indent:
                mapping[key], index = parse_block(index, lines[index][1])
            else:
                mapping[key] = None
        return mapping, index

    parsed, _ = parse_block(0, lines[0][1])
    return parsed


def load_feature_map(map_path: Path):
    return parse_feature_map_yaml(map_path.read_text(encoding="utf-8"))


TEST_TARGET_DIRS = ("LocalTranscriberTests", "LocalTranscriberUITests")


def index_test_classes(root: Path):
    """テストクラス名 -> 所属ターゲット名。ユニット・UI 両ターゲットを走査する。
    1ファイルに複数クラスがあり得るためクラス単位で索引する。"""
    test_classes = {}
    for target in TEST_TARGET_DIRS:
        target_dir = root / target
        if not target_dir.is_dir():
            continue
        for path in target_dir.rglob("*.swift"):
            for line in path.read_text(encoding="utf-8").splitlines():
                if line.lstrip().startswith("//"):
                    continue
                for class_name in re.findall(r"(?:final )?class (\w+Tests)\s*:\s*XCTestCase\b", line):
                    test_classes[class_name] = target
    return test_classes


def main(argv=None) -> int:
    parser = argparse.ArgumentParser()
    parser.add_argument("--root", type=Path, default=Path(__file__).resolve().parent.parent)
    args = parser.parse_args(argv)
    root = args.root
    map_path = root / "docs/feature-map.yml"
    try:
        data = load_feature_map(map_path)
    except (OSError, ValueError) as error:
        print(f"Feature map parse failed: {error}", file=sys.stderr)
        return 1
    errors = []

    if not isinstance(data, dict) or not isinstance(data.get("features"), list):
        errors.append("feature-map.yml must have a top-level 'features' list")
        features = []
    else:
        features = data["features"]

    # テストクラス名 -> 所属ターゲット（ユニット・UI 両方）。automated 参照の解決に使う。
    test_classes = index_test_classes(root)

    ids = set()
    for index, feature in enumerate(features):
        where = f"features[{index}]"
        if not isinstance(feature, dict):
            errors.append(f"{where}: feature entry must be a mapping")
            continue
        for key in ("id", "name", "summary", "user_surface", "verify"):
            if key not in feature:
                errors.append(f"{where}: missing required key '{key}'")
        feature_id = feature.get("id", f"#{index}")
        if feature_id in ids:
            errors.append(f"{where}: duplicate id '{feature_id}'")
        ids.add(feature_id)

        verify = feature.get("verify")
        if not isinstance(verify, dict):
            errors.append(f"{where}: 'verify' must be a mapping")
            continue
        automated = verify.get("automated") or []
        if not isinstance(automated, list):
            errors.append(f"{feature_id}: 'verify.automated' must be a list")
            automated = []
        if not automated and not verify.get("manual"):
            errors.append(f"{feature_id}: neither automated tests nor a manual verification note is declared")
        for ref in automated:
            if ref not in test_classes:
                errors.append(f"{feature_id}: automated ref '{ref}' matches no XCTestCase class in LocalTranscriberTests or LocalTranscriberUITests")

    for feature_id in ids:
        if not isinstance(feature_id, str) or not re.fullmatch(r"[a-z0-9]+(-[a-z0-9]+)*", feature_id):
            errors.append(f"feature id '{feature_id}' must be a kebab-case string")

    if errors:
        print("Feature map validation failed:")
        for error in errors:
            print(f"  {error}")
        return 1
    print(f"OK: {len(features)} features validated; all automated refs resolve to test files")
    return 0


if __name__ == "__main__":
    sys.exit(main())
