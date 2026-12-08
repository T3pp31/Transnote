#!/usr/bin/env python3
"""docs/feature-map.yml の構造と検証参照の整合性を検査する。"""

import re
import sys
from pathlib import Path

try:
    import yaml
except ImportError:
    print("PyYAML is required: pip install pyyaml", file=sys.stderr)
    sys.exit(2)

ROOT = Path(__file__).resolve().parent.parent


def main() -> int:
    map_path = ROOT / "docs/feature-map.yml"
    data = yaml.safe_load(map_path.read_text(encoding="utf-8"))
    errors = []

    if not isinstance(data, dict) or "features" not in data:
        errors.append("feature-map.yml must have a top-level 'features' list")
        features = []
    else:
        features = data["features"]

    # テストクラス名 -> 定義ファイル。1ファイルに複数クラスがあり得るためクラス単位で索引する。
    test_classes = {}
    for path in (ROOT / "LocalTranscriberTests").glob("*.swift"):
        for class_name in re.findall(r"(?:final )?class (\w+Tests)\b", path.read_text(encoding="utf-8")):
            test_classes[class_name] = path.stem

    ids = set()
    for index, feature in enumerate(features):
        where = f"features[{index}]"
        for key in ("id", "name", "summary", "user_surface", "verify"):
            if key not in feature:
                errors.append(f"{where}: missing required key '{key}'")
        feature_id = feature.get("id", f"#{index}")
        if feature_id in ids:
            errors.append(f"{where}: duplicate id '{feature_id}'")
        ids.add(feature_id)

        verify = feature.get("verify") or {}
        automated = verify.get("automated") or []
        if not automated and not verify.get("manual"):
            errors.append(f"{feature_id}: neither automated tests nor a manual verification note is declared")
        for ref in automated:
            if ref not in test_classes:
                errors.append(f"{feature_id}: automated ref '{ref}' matches no XCTestCase class in LocalTranscriberTests")

    for feature_id in ids:
        if not re.fullmatch(r"[a-z0-9]+(-[a-z0-9]+)*", feature_id):
            errors.append(f"feature id '{feature_id}' must be kebab-case")

    if errors:
        print("Feature map validation failed:")
        for error in errors:
            print(f"  {error}")
        return 1
    print(f"OK: {len(features)} features validated; all automated refs resolve to test files")
    return 0


if __name__ == "__main__":
    sys.exit(main())
