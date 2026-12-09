#!/usr/bin/env python3
"""Verify the embedded Whisper model integrity manifest without compiling the app."""

from pathlib import Path
import plistlib
import re
import runpy
import unittest


ROOT = Path(__file__).resolve().parent.parent
SOURCE = (ROOT / "LocalTranscriber/Services/ModelIntegrityManifest.swift").read_text(encoding="utf-8")


def parse_manifest():
    block_match = re.search(
        r"// MODEL_INTEGRITY_MANIFEST_BEGIN\n(?P<block>.*?)\n// MODEL_INTEGRITY_MANIFEST_END",
        SOURCE,
        re.DOTALL,
    )
    if not block_match:
        raise AssertionError("generated manifest marker が見つかりません")
    block = block_match.group("block")

    revision_match = re.search(r'static let revision = "([0-9a-f]{40})"', block)
    if not revision_match:
        raise AssertionError("40 hex chars の pinned revision が見つかりません")

    manifest = {}
    current_model = None
    for line in block.splitlines():
        model_match = re.match(r'        "([^"]+)": \[', line)
        if model_match:
            current_model = model_match.group(1)
            manifest[current_model] = {}
            continue
        if line == "        ],":
            current_model = None
            continue
        file_match = re.match(r'            "([^"]+)": "([0-9a-f]{64})",', line)
        if file_match and current_model:
            path, sha256 = file_match.groups()
            if path in manifest[current_model]:
                raise AssertionError(f"duplicate manifest path: {current_model}/{path}")
            manifest[current_model][path] = sha256
    return revision_match.group(1), manifest


class ModelIntegrityManifestTests(unittest.TestCase):
    def test_manifest_covers_all_configured_models_with_sha256_hashes(self):
        _, manifest = parse_manifest()
        defaults = plistlib.loads((ROOT / "Config/Defaults.plist").read_bytes())
        configured = {
            model["whisperKitModelName"]
            for model in defaults["Models"]
        }

        self.assertEqual(set(manifest), configured)
        for model, files in manifest.items():
            with self.subTest(model=model):
                self.assertGreaterEqual(len(files), 10)
                self.assertIn("config.json", files)
                self.assertTrue(any(path.endswith("weights/weight.bin") for path in files))
                for path in files:
                    self.assertFalse(path.startswith("/"))
                    self.assertNotIn("..", path.split("/"))


    def test_generator_escapes_swift_string_literals(self):
        namespace = runpy.run_path(str(ROOT / "scripts/generate-model-integrity-manifest.py"))
        literal = namespace["swift_string_literal"]
        self.assertEqual(literal('plain'), '"plain"')
        self.assertEqual(literal('quote"backslash\\newline\n'), '"quote\\"backslash\\\\newline\\n"')

    def test_revision_is_not_a_mutable_branch_name(self):
        revision, _ = parse_manifest()
        self.assertNotEqual(revision, "main")
        self.assertRegex(revision, r"^[0-9a-f]{40}$")


if __name__ == "__main__":
    unittest.main()
