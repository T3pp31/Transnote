#!/usr/bin/env python3
"""Generate the embedded Whisper model integrity manifest for a reviewed Hugging Face revision.

Usage:
    python3 scripts/generate-model-integrity-manifest.py --revision <40-char-commit-sha>

The printed Swift enum replaces ModelIntegrityManifest in ModelIntegrityManifest.swift.
Network access is required. Review the upstream diff before trusting a new revision.
"""

import argparse
import hashlib
import json
import plistlib
import re
import sys
import urllib.parse
import urllib.request
from pathlib import Path


ROOT = Path(__file__).resolve().parent.parent
REPO = "argmaxinc/whisperkit-coreml"


def fetch_json(url):
    with urllib.request.urlopen(url, timeout=30) as response:
        return json.load(response)


def fetch_bytes(url, expected_size):
    with urllib.request.urlopen(url, timeout=30) as response:
        body = response.read()
    if len(body) != expected_size:
        raise RuntimeError(f"size mismatch for {url}: expected {expected_size}, got {len(body)}")
    return body


def configured_variants():
    defaults = plistlib.loads((ROOT / "Config/Defaults.plist").read_bytes())
    return [model["whisperKitModelName"] for model in defaults["Models"]]


def generate(revision, variants):
    output = {}
    for variant in variants:
        folder = f"openai_whisper-{variant}"
        quoted_folder = urllib.parse.quote(folder, safe="")
        tree_url = (
            f"https://huggingface.co/api/models/{REPO}/tree/{revision}/{quoted_folder}"
            "?recursive=true&expand=true"
        )
        entries = fetch_json(tree_url)
        files = {}
        for entry in entries:
            if entry.get("type") != "file":
                continue
            repo_path = entry["path"]
            relative_path = repo_path.removeprefix(folder + "/")
            if relative_path == repo_path:
                raise RuntimeError(f"unexpected path outside {folder}: {repo_path}")
            if "lfs" in entry:
                sha256 = entry["lfs"]["oid"]
            else:
                resolve_url = (
                    f"https://huggingface.co/{REPO}/resolve/{revision}/"
                    + urllib.parse.quote(repo_path, safe="/")
                )
                sha256 = hashlib.sha256(fetch_bytes(resolve_url, entry["size"])).hexdigest()
            if not re.fullmatch(r"[0-9a-f]{64}", sha256):
                raise RuntimeError(f"invalid SHA256 for {repo_path}: {sha256}")
            files[relative_path] = sha256
        if not files:
            raise RuntimeError(f"no files found for {folder} at {revision}")
        output[variant] = dict(sorted(files.items()))
    return output


def swift_string_literal(value):
    escapes = {
        "\\": "\\\\",
        '"': '\\"',
        "\n": "\\n",
        "\r": "\\r",
        "\t": "\\t",
        "\0": "\\0",
    }
    escaped = "".join(
        escapes.get(char, char if ord(char) >= 0x20 and ord(char) != 0x7F else f"\\u{{{ord(char):x}}}")
        for char in value
    )
    return f'"{escaped}"'


def print_swift(revision, manifest):
    print('// MODEL_INTEGRITY_MANIFEST_BEGIN')
    print('/// `argmaxinc/whisperkit-coreml` のピン留めリビジョン。')
    print('/// LFS ファイルは Hugging Face API の LFS OID（SHA256）、非 LFS ファイルは同リビジョンから取得した実bytesのSHA256。')
    print('enum ModelIntegrityManifest {')
    print(f"    static let revision = {swift_string_literal(revision)}")
    print('    static let files: [String: [String: String]] = [')
    for variant, files in manifest.items():
        print(f"        {swift_string_literal(variant)}: [")
        for path, sha256 in files.items():
            path_literal = swift_string_literal(path)
            sha256_literal = swift_string_literal(sha256)
            entry = f"            {path_literal}: {sha256_literal},"
            if len(entry) <= 120:
                print(entry)
            else:
                print(f"            {path_literal}:")
                print(f"                {sha256_literal},")
        print('        ],')
    print('    ]')
    print('}')
    print('// MODEL_INTEGRITY_MANIFEST_END')


def main():
    parser = argparse.ArgumentParser()
    parser.add_argument("--revision", required=True, help="reviewed immutable Hugging Face commit SHA")
    args = parser.parse_args()
    if not re.fullmatch(r"[0-9a-f]{40}", args.revision):
        parser.error("--revision must be a 40-character lowercase commit SHA")

    try:
        manifest = generate(args.revision, configured_variants())
    except (OSError, RuntimeError, KeyError) as error:
        print(f"error: {error}", file=sys.stderr)
        return 1
    print_swift(args.revision, manifest)
    return 0


if __name__ == "__main__":
    raise SystemExit(main())
