#!/usr/bin/env python3
"""Check Swift architecture boundaries against Config/architecture.json."""

import argparse
import json
import re
import sys
from collections import Counter, defaultdict
from dataclasses import dataclass
from hashlib import sha256
from pathlib import Path

from source_roots import load_source_roots, reject_legacy_source_root_keys


@dataclass(frozen=True)
class Occurrence:
    rule_id: str
    file: str
    line: int
    symbol: str
    line_hash: str
    message: str
    fix: str


def blank_range(chars, start, end):
    for index in range(start, min(end, len(chars))):
        if chars[index] != "\n":
            chars[index] = " "


def string_start_at(text, index):
    if text.startswith('"""', index):
        return index + 3, '"""', False
    if text.startswith('"', index):
        return index + 1, '"', False
    if index < len(text) and text[index] == "#":
        cursor = index
        while cursor < len(text) and text[cursor] == "#":
            cursor += 1
        hashes = cursor - index
        if text.startswith('"""', cursor):
            return cursor + 3, '"""' + ("#" * hashes), True
        if cursor < len(text) and text[cursor] == '"':
            return cursor + 1, '"' + ("#" * hashes), True
    return None


def comment_end_at(text, index):
    if text.startswith("//", index):
        end = text.find("\n", index)
        return len(text) if end == -1 else end
    if not text.startswith("/*", index):
        return None
    depth = 1
    cursor = index + 2
    while cursor < len(text) and depth:
        if text.startswith("/*", cursor):
            depth += 1
            cursor += 2
        elif text.startswith("*/", cursor):
            depth -= 1
            cursor += 2
        else:
            cursor += 1
    return cursor


def interpolation_end_at(text, index):
    depth = 1
    cursor = index
    while cursor < len(text):
        comment_end = comment_end_at(text, cursor)
        if comment_end is not None:
            cursor = comment_end
            continue
        string_start = string_start_at(text, cursor)
        if string_start is not None:
            cursor = parse_string_literal(text, cursor)[0]
            continue
        if text[cursor] == "(":
            depth += 1
        elif text[cursor] == ")":
            depth -= 1
            if depth == 0:
                return cursor, cursor + 1
        cursor += 1
    return len(text), len(text)


def parse_string_literal(text, index):
    start = string_start_at(text, index)
    if start is None:
        raise ValueError("no string literal at index")
    content_start, delimiter, raw = start
    quote_length = 3 if delimiter.startswith('"""') else 1
    hash_count = len(delimiter) - quote_length
    interpolation_prefix = "\\" + ("#" * hash_count) + "("
    interpolations = []
    cursor = content_start
    while cursor < len(text):
        if text.startswith(delimiter, cursor):
            return cursor + len(delimiter), interpolations
        if text.startswith(interpolation_prefix, cursor):
            expression_start = cursor + len(interpolation_prefix)
            expression_end, after_expression = interpolation_end_at(text, expression_start)
            interpolations.append((expression_start, expression_end))
            cursor = after_expression
            continue
        if not raw and text[cursor] == "\\":
            cursor += 2
        else:
            cursor += 1
    return len(text), interpolations


def mask_code_range(chars, text, start, end):
    index = start
    while index < end:
        comment_end = comment_end_at(text, index)
        if comment_end is not None:
            blank_range(chars, index, min(comment_end, end))
            index = comment_end
            continue

        if string_start_at(text, index) is not None:
            string_end, interpolations = parse_string_literal(text, index)
            blank_range(chars, index, min(string_end, end))
            for expression_start, expression_end in interpolations:
                if expression_start < end:
                    expression_end = min(expression_end, end)
                    for position in range(expression_start, expression_end):
                        chars[position] = text[position]
                    mask_code_range(chars, text, expression_start, expression_end)
            index = string_end
            continue

        index += 1


def mask_swift_comments_and_strings(text):
    chars = list(text)
    mask_code_range(chars, text, 0, len(text))
    return "".join(chars)


def extract_swift_comments(text):
    chars = ["\n" if ch == "\n" else " " for ch in text]
    index = 0
    end = len(text)
    while index < end:
        comment_end = comment_end_at(text, index)
        if comment_end is not None:
            for pos in range(index, min(comment_end, end)):
                chars[pos] = text[pos]
            index = comment_end
            continue
        if string_start_at(text, index) is not None:
            string_end, _ = parse_string_literal(text, index)
            index = string_end
            continue
        index += 1
    return "".join(chars)


def normalized_line_hash(line):
    normalized = re.sub(r"\s+", "", line)
    return sha256(normalized.encode("utf-8")).hexdigest()[:20]


def load_json(path, description):
    try:
        return json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        raise ValueError(f"{description} not found: {path}")
    except json.JSONDecodeError as error:
        raise ValueError(f"{description} is invalid JSON: {path}:{error.lineno}: {error}")


def deduplicate(values):
    result = []
    seen = set()
    for value in values:
        if value not in seen:
            seen.add(value)
            result.append(value)
    return result


def validate_named_sets(config, key):
    sets = config.get(key, {})
    if not isinstance(sets, dict):
        raise ValueError(f"architecture config {key} must be an object")
    for name, values in sets.items():
        if not isinstance(name, str) or not name:
            raise ValueError(f"architecture config {key} contains an invalid set name")
        if not isinstance(values, list) or not values or not all(isinstance(value, str) and value for value in values):
            raise ValueError(f"architecture config {key}.{name} must be a non-empty string list")
        if len(values) != len(set(values)):
            raise ValueError(f"architecture config {key}.{name} contains duplicate entries")


def expand_config_references(config):
    """Resolve shared symbol/file sets before validating and scanning rules."""
    rules = config.get("rules")
    if not isinstance(rules, list):
        raise ValueError("architecture config has no rules list")
    for rule in rules:
        if not isinstance(rule, dict):
            raise ValueError("architecture config rules must be objects")
        if not isinstance(rule.get("id"), str) or not rule["id"]:
            raise ValueError("architecture config rules require a non-empty string id")
    validate_named_sets(config, "symbolSets")
    validate_named_sets(config, "exemptFileSets")
    symbol_sets = config.get("symbolSets", {})
    file_sets = config.get("exemptFileSets", {})

    expanded = dict(config)
    expanded_rules = []
    for rule in config.get("rules", []):
        expanded_rule = dict(rule)
        if "symbolSets" in expanded_rule:
            set_names = expanded_rule["symbolSets"]
            if not isinstance(set_names, list) or not all(isinstance(name, str) for name in set_names):
                raise ValueError(f"{rule['id']} symbolSets must be a string list")
            unknown = sorted(set(set_names) - set(symbol_sets))
            if unknown:
                raise ValueError(f"{rule['id']} references unknown symbolSets: {', '.join(unknown)}")
            symbols = []
            for name in set_names:
                symbols.extend(symbol_sets[name])
            symbols.extend(expanded_rule.get("symbols", []))
            expanded_rule["symbols"] = deduplicate(symbols)
        if "exemptFileSets" in expanded_rule:
            set_names = expanded_rule["exemptFileSets"]
            if not isinstance(set_names, list) or not all(isinstance(name, str) for name in set_names):
                raise ValueError(f"{rule['id']} exemptFileSets must be a string list")
            unknown = sorted(set(set_names) - set(file_sets))
            if unknown:
                raise ValueError(f"{rule['id']} references unknown exemptFileSets: {', '.join(unknown)}")
            files = []
            for name in set_names:
                files.extend(file_sets[name])
            files.extend(expanded_rule.get("exempt_files", []))
            expanded_rule["exempt_files"] = deduplicate(files)
        expanded_rules.append(expanded_rule)
    expanded["rules"] = expanded_rules
    return expanded


def layer_for(path, layers):
    for layer, definition in layers.items():
        for prefix in definition.get("paths", []):
            normalized = prefix.rstrip("/")
            if path == normalized or path.startswith(normalized + "/"):
                return layer
    return None


def validate_config(config):
    if config.get("version") != 1:
        raise ValueError("Config/architecture.json must declare version 1")
    reject_legacy_source_root_keys(config, "architecture config")
    if not isinstance(config.get("layers"), dict) or not config["layers"]:
        raise ValueError("architecture config has no layers")
    if not isinstance(config.get("rules"), list):
        raise ValueError("architecture config has no rules list")

    layer_paths = []
    for layer, definition in config["layers"].items():
        paths = definition.get("paths")
        if not isinstance(paths, list) or not paths:
            raise ValueError(f"architecture layer {layer} has no paths")
        for raw_path in paths:
            if not isinstance(raw_path, str) or not raw_path.strip("/"):
                raise ValueError(f"architecture layer {layer} has an invalid path: {raw_path}")
            normalized = raw_path.rstrip("/")
            for existing_layer, existing_path in layer_paths:
                if normalized == existing_path:
                    raise ValueError(
                        f"architecture layer paths overlap: {layer} and {existing_layer} both use {normalized}"
                    )
                if normalized.startswith(existing_path + "/") or existing_path.startswith(normalized + "/"):
                    raise ValueError(
                        f"architecture layer paths overlap: {normalized} ({layer}) and {existing_path} ({existing_layer})"
                    )
            layer_paths.append((layer, normalized))
    valid_kinds = {"forbidden_imports", "forbidden_symbols", "forbidden_patterns"}
    for rule in config["rules"]:
        missing = {"id", "layers", "kind", "message", "fix"} - set(rule)
        if missing:
            raise ValueError(f"architecture rule is missing {sorted(missing)}: {rule}")
        if rule["kind"] not in valid_kinds:
            raise ValueError(f"{rule['id']} has unsupported kind {rule['kind']}")
        unknown_layers = sorted(set(rule["layers"]) - set(config["layers"]))
        if unknown_layers:
            raise ValueError(f"{rule['id']} references unknown layers: {', '.join(unknown_layers)}")
        if rule["kind"] == "forbidden_imports" and not rule.get("imports"):
            raise ValueError(f"{rule['id']} has no imports")
        if rule["kind"] == "forbidden_symbols" and not rule.get("symbols"):
            raise ValueError(f"{rule['id']} has no symbols")
        if rule["kind"] == "forbidden_patterns":
            patterns = rule.get("patterns")
            if not patterns:
                raise ValueError(f"{rule['id']} has no patterns")
            for pattern in patterns:
                if "name" not in pattern or "pattern" not in pattern:
                    raise ValueError(f"{rule['id']} has an incomplete pattern")
                try:
                    re.compile(pattern["pattern"])
                except re.error as error:
                    raise ValueError(f"{rule['id']} has invalid regex for {pattern['name']}: {error}") from error


EXEMPT_MARKER_RE = re.compile(r"architecture-exempt:\s*([A-Z0-9-]+)(?:\s*(?:—|--|:|-)\s*(.+?))?\s*$")


def scan_file(path, root, config):
    relative = path.relative_to(root).as_posix()
    layer = layer_for(relative, config["layers"])
    if layer is None:
        return [], [], []

    original = path.read_text(encoding="utf-8")
    masked = mask_swift_comments_and_strings(original)
    comments_only_text = extract_swift_comments(original)
    lines = masked.splitlines()
    original_lines = original.splitlines()
    comment_lines = comments_only_text.splitlines()
    occurrences = []
    declared_exemptions = {}
    invalid_exemptions = []
    for line_number, line in enumerate(comment_lines, start=1):
        match = EXEMPT_MARKER_RE.search(line)
        if not match:
            continue
        rule_id = match.group(1)
        reason = (match.group(2) or "").strip().rstrip("*/").strip()
        if len(re.sub(r"\s+", "", reason)) < 4:
            invalid_exemptions.append((relative, line_number, rule_id))
        else:
            declared_exemptions.setdefault(rule_id, []).append(line_number)
    used_exemptions = set()

    for rule in config["rules"]:
        if layer not in rule["layers"]:
            continue
        if relative in rule.get("exempt_files", []):
            continue

        if rule.get("comments_only"):
            scan_lines = comment_lines
        elif rule.get("scan_comments"):
            scan_lines = original_lines
        else:
            scan_lines = lines
        regex_flags = re.IGNORECASE if rule.get("case_insensitive") else 0

        def add(line_number, symbol):
            # 恒久的な封じ込め点は行単位のマーカーコメントで免除する。
            # baseline（移行期の負債の台帳）とは区別し、マーカーがコードと一緒に動くようにする。
            candidate_lines = [line_number]
            if line_number - 1 >= 1:
                candidate_lines.append(line_number - 1)
            declared_for_rule = set(declared_exemptions.get(rule["id"], []))
            for marker_line in candidate_lines:
                if marker_line in declared_for_rule:
                    used_exemptions.add((relative, marker_line, rule["id"]))
                    return
            line_text = scan_lines[line_number - 1] if line_number - 1 < len(scan_lines) else ""
            occurrences.append(
                Occurrence(
                    rule_id=rule["id"],
                    file=relative,
                    line=line_number,
                    symbol=symbol,
                    line_hash=normalized_line_hash(line_text),
                    message=rule["message"],
                    fix=rule["fix"],
                )
            )

        if rule["kind"] == "forbidden_imports":
            imports = set(rule["imports"])
            for line_number, line in enumerate(lines, start=1):
                match = re.match(
                    r"^\s*(?:@[A-Za-z_][A-Za-z0-9_]*(?:\([^\n]*\))?\s+)*"
                    r"import\s+(?:class|struct|enum|protocol|func|var)?\s*([A-Za-z_][A-Za-z0-9_]*)",
                    line,
                )
                if match and match.group(1) in imports:
                    add(line_number, match.group(1))
        elif rule["kind"] == "forbidden_symbols":
            expressions = {
                symbol: re.compile(
                    r"(?<![A-Za-z0-9_])" + re.escape(symbol) + (r"(?![A-Za-z0-9_])" if symbol[-1].isalnum() or symbol[-1] == "_" else ""),
                    regex_flags,
                )
                for symbol in rule["symbols"]
            }
            for line_number, line in enumerate(scan_lines, start=1):
                for symbol, expression in expressions.items():
                    for _ in expression.finditer(line):
                        add(line_number, symbol)
        else:
            patterns = [
                (item["name"], re.compile(item["pattern"], regex_flags))
                for item in rule["patterns"]
            ]
            for line_number, line in enumerate(scan_lines, start=1):
                for name, expression in patterns:
                    for _ in expression.finditer(line):
                        add(line_number, name)

    unused = []
    for rule_id, line_numbers in declared_exemptions.items():
        for line_number in line_numbers:
            if (relative, line_number, rule_id) not in used_exemptions:
                unused.append((relative, line_number, rule_id))
    return occurrences, unused, invalid_exemptions


def scan(root, config, source_roots):
    occurrences = []
    unused_exemptions = []
    invalid_exemptions = []
    for source_root_name in source_roots:
        source_root = root / source_root_name
        if not source_root.is_dir():
            raise ValueError(f"source root not found: {source_root}")
        unclassified = []
        for path in sorted(source_root.rglob("*.swift")):
            relative = path.relative_to(root).as_posix()
            if layer_for(relative, config["layers"]) is None:
                unclassified.append(relative)
            else:
                file_occurrences, file_unused, file_invalid = scan_file(path, root, config)
                occurrences.extend(file_occurrences)
                unused_exemptions.extend(file_unused)
                invalid_exemptions.extend(file_invalid)
        if unclassified:
            raise ValueError(
                "Swift files are not assigned to an architecture layer: "
                + ", ".join(unclassified)
                + ". Add the owning layer path to Config/architecture.json."
            )
    if invalid_exemptions:
        details = ", ".join(f"{file}:{line} ({rule})" for file, line, rule in invalid_exemptions)
        raise ValueError(
            "architecture-exempt markers must include a justification after '—' or ':': "
            + details
            + ". Fix the underlying violation, or document why this line is an approved containment point."
        )
    if unused_exemptions:
        details = ", ".join(f"{file}:{line} ({rule})" for file, line, rule in unused_exemptions)
        raise ValueError(
            "architecture-exempt markers no longer match any violation: "
            + details
            + ". Remove the stale markers, or restore the containment they documented."
        )
    return occurrences


def occurrence_key(occurrence):
    return (occurrence.rule_id, occurrence.file, occurrence.symbol)


def baseline_key(entry):
    return (entry["rule"], entry["file"], entry["symbol"])


def load_baseline(path):
    data = load_json(path, "architecture baseline")
    if data.get("version") != 1 or not isinstance(data.get("entries"), list):
        raise ValueError("architecture baseline must declare version 1 and an entries list")
    baseline = defaultdict(Counter)
    reasons = {}
    for entry in data["entries"]:
        for field in ("rule", "file", "symbol", "line_hashes"):
            if field not in entry:
                raise ValueError(f"baseline entry is missing {field}: {entry}")
        key = baseline_key(entry)
        baseline[key].update(entry["line_hashes"])
        reasons[key] = entry.get("reason", "")
    return baseline, reasons


def write_baseline(path, occurrences):
    existing_reasons = {}
    if path.exists():
        try:
            _, existing_reasons = load_baseline(path)
        except ValueError:
            existing_reasons = {}

    grouped = defaultdict(list)
    for occurrence in occurrences:
        grouped[occurrence_key(occurrence)].append(occurrence.line_hash)

    entries = []
    for (rule, file, symbol), hashes in sorted(grouped.items()):
        entries.append(
            {
                "rule": rule,
                "file": file,
                "symbol": symbol,
                "line_hashes": hashes,
                "reason": existing_reasons.get((rule, file, symbol))
                or "Existing violation accepted temporarily during the architecture migration.",
            }
        )
    payload = {"version": 1, "entries": entries}
    path.parent.mkdir(parents=True, exist_ok=True)
    path.write_text(json.dumps(payload, indent=2, ensure_ascii=False) + "\n", encoding="utf-8")


def compare_with_baseline(occurrences, baseline):
    actual = defaultdict(Counter)
    for occurrence in occurrences:
        actual[occurrence_key(occurrence)][occurrence.line_hash] += 1

    uncovered = {}
    stale = {}
    for key in sorted(set(actual) | set(baseline)):
        missing = actual[key] - baseline[key]
        extra = baseline[key] - actual[key]
        if missing:
            uncovered[key] = missing
        if extra:
            stale[key] = extra
    return uncovered, stale


def print_uncovered(occurrences, uncovered):
    print("Architecture boundary violations without baseline approval:")
    emitted_rules = set()
    count = 0
    for occurrence in sorted(occurrences, key=lambda item: (item.file, item.line, item.rule_id, item.symbol)):
        key = occurrence_key(occurrence)
        if key not in uncovered or uncovered[key][occurrence.line_hash] <= 0:
            continue
        uncovered[key][occurrence.line_hash] -= 1
        count += 1
        print(f"  {occurrence.file}:{occurrence.line}: {occurrence.rule_id}: {occurrence.symbol}")
        if occurrence.rule_id not in emitted_rules:
            emitted_rules.add(occurrence.rule_id)
            print(f"    why: {occurrence.message}")
            print(f"    fix: {occurrence.fix}")
    print(f"  total: {count} unapproved occurrence(s)")


def print_stale(stale, reasons):
    print("Architecture baseline contains entries for violations that no longer exist:")
    count = 0
    for (rule, file, symbol), hashes in sorted(stale.items()):
        amount = sum(hashes.values())
        count += amount
        print(f"  {file}: {rule}: {symbol}: {amount} stale occurrence(s)")
        reason = reasons.get((rule, file, symbol))
        if reason:
            print(f"    accepted reason: {reason}")
    print(f"  total: {count} stale occurrence(s)")
    print("  fix: remove or regenerate only the cleared baseline entries after confirming no replacement violation was introduced.")


def parse_args(argv):
    parser = argparse.ArgumentParser(description=__doc__)
    parser.add_argument(
        "--root",
        type=Path,
        default=Path(__file__).resolve().parent.parent,
        help="repository root",
    )
    parser.add_argument("--config", type=Path, default=Path("Config/architecture.json"))
    parser.add_argument("--baseline", type=Path, default=Path("Config/architecture-baseline.json"))
    parser.add_argument("--write-baseline", action="store_true", help="rewrite the baseline from current violations")
    return parser.parse_args(argv)


def main(argv=None):
    args = parse_args(argv or sys.argv[1:])
    root = args.root.resolve()
    config_path = args.config if args.config.is_absolute() else root / args.config
    baseline_path = args.baseline if args.baseline.is_absolute() else root / args.baseline

    try:
        config = load_json(config_path, "architecture config")
        config = expand_config_references(config)
        validate_config(config)
        source_roots = load_source_roots(root)
        occurrences = scan(root, config, source_roots)
        if args.write_baseline:
            write_baseline(baseline_path, occurrences)
            print(f"Wrote {len(occurrences)} architecture baseline occurrence(s) to {baseline_path}")
            return 0

        baseline, baseline_reasons = load_baseline(baseline_path)
        unknown_rules = sorted({key[0] for key in baseline} - {rule["id"] for rule in config["rules"]})
        if unknown_rules:
            raise ValueError(f"baseline references unknown architecture rules: {', '.join(unknown_rules)}")

        uncovered, stale = compare_with_baseline(occurrences, baseline)
        failed = False
        if uncovered:
            print_uncovered(occurrences, uncovered)
            failed = True
        if stale:
            if uncovered:
                print()
            print_stale(stale, baseline_reasons)
            failed = True
        if failed:
            return 1

        print(
            f"OK: architecture boundaries checked; "
            f"{len(occurrences)} existing violation occurrence(s) are exactly covered by baseline"
        )
        return 0
    except ValueError as error:
        print(f"FAIL: {error}", file=sys.stderr)
        return 2


if __name__ == "__main__":
    sys.exit(main())
