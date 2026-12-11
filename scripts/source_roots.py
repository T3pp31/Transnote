"""Shared Swift source-root configuration for static checkers."""

import json
from pathlib import Path


def load_source_roots(root):
    path = root / "Config/source-roots.json"
    try:
        payload = json.loads(path.read_text(encoding="utf-8"))
    except FileNotFoundError:
        raise ValueError(f"source-roots config not found: {path}")
    except json.JSONDecodeError as error:
        raise ValueError(f"source-roots config is invalid JSON: {path}:{error.lineno}: {error}")

    roots = payload.get("sourceRoots")
    if payload.get("version") != 1 or not isinstance(roots, list) or not roots:
        raise ValueError("source-roots config requires version 1 and a non-empty sourceRoots list")
    if not all(isinstance(item, str) and item.strip("/") for item in roots):
        raise ValueError("source-roots config sourceRoots must contain non-empty strings")
    if len(roots) != len(set(roots)):
        raise ValueError("source-roots config sourceRoots contains duplicate entries")
    return roots
