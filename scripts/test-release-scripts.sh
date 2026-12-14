#!/usr/bin/env bash
# Release / Pages / CI 用スクリプトの自動テスト。
set -euo pipefail

ROOT="$(cd "$(dirname "$0")/.." && pwd)"
python3 "$ROOT/scripts/test-distribution-app-name.py"
python3 "$ROOT/scripts/test-xcode-version.py"
bash "$ROOT/scripts/test-create-dmg.sh"

python3 "$ROOT/scripts/test-ci-package-resolved.py"
python3 "$ROOT/scripts/test-model-integrity-manifest.py"
python3 "$ROOT/scripts/test-checkpoint-privacy.py"
python3 "$ROOT/scripts/test-architecture-checker.py"
python3 "$ROOT/scripts/test-generate-site-config.py"
bash "$ROOT/scripts/test-install-transnote.sh"

if ! (cd "$ROOT" && python3 scripts/check-architecture.py); then
  echo "FAIL: architecture boundary violations are not exactly covered by baseline" >&2
  exit 1
fi
echo "PASS: architecture boundary baseline is exact"

WORK=$(mktemp -d)
trap 'rm -rf "$WORK"' EXIT

mkdir -p "$WORK/LocalTranscriber.xcodeproj" "$WORK/scripts"
cat > "$WORK/LocalTranscriber.xcodeproj/project.pbxproj" <<'PBX'
				MARKETING_VERSION = 0.1.5;
				CURRENT_PROJECT_VERSION = 1;
				MARKETING_VERSION = 0.1.5;
PBX

cp "$ROOT/scripts/set-marketing-version.sh" "$WORK/scripts/"
(cd "$WORK" && bash scripts/set-marketing-version.sh 0.2.0)

if [[ "$(grep -c 'MARKETING_VERSION = 0.2.0;' "$WORK/LocalTranscriber.xcodeproj/project.pbxproj")" -ne 2 ]]; then
  echo "FAIL: set-marketing-version.sh did not update MARKETING_VERSION" >&2
  exit 1
fi

if grep -q 'MARKETING_VERSION = 0.1.5;' "$WORK/LocalTranscriber.xcodeproj/project.pbxproj"; then
  echo "FAIL: old MARKETING_VERSION remains after update" >&2
  exit 1
fi

echo "PASS: set-marketing-version.sh"
bash "$ROOT/scripts/test-install-transnote-fresh.sh"

if (cd "$WORK" && bash scripts/set-marketing-version.sh bad-version >/dev/null 2>&1); then
  echo "FAIL: invalid version should fail" >&2
  exit 1
fi
echo "PASS: invalid version rejected"
python3 "$ROOT/scripts/test-install-transnote.py"

if ! grep -q 'MARKETING_VERSION = 0.2.0;' "$WORK/LocalTranscriber.xcodeproj/project.pbxproj"; then
  echo "FAIL: valid version was not persisted after invalid input" >&2
  exit 1
fi
echo "PASS: invalid version preserves valid value"
bash "$ROOT/scripts/test-install-transnote-temp.sh"

cp "$ROOT/scripts/verify-xcode-project.py" "$WORK/scripts/"

if ! (cd "$ROOT" && python3 scripts/verify-xcode-project.py); then
  echo "FAIL: Xcode project build phase references should resolve" >&2
  exit 1
fi
echo "PASS: Xcode project build phase references resolve"

python3 - "$ROOT" "$WORK" <<'PYFIXTURE'
from pathlib import Path
import re
import sys

root, work = map(Path, sys.argv[1:])
source = (root / "LocalTranscriber.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
match = re.search(
    r"^		([0-9A-F]{24}) /\* Frameworks \*/ = \{\n\t\t\tisa = PBXFrameworksBuildPhase;",
    source,
    re.MULTILINE,
)
if not match:
    raise SystemExit("FAIL: could not locate Frameworks phase fixture")
original_id = match.group(1)
unresolved_id = original_id[:-1] + ("0" if original_id[-1] != "0" else "1")
definition = match.group(0)
replacement = definition.replace(original_id, unresolved_id, 1)
(work / "LocalTranscriber.xcodeproj/project.pbxproj").write_text(
    source.replace(definition, replacement, 1),
    encoding="utf-8",
)
PYFIXTURE

if (cd "$WORK" && python3 scripts/verify-xcode-project.py >/dev/null 2>&1); then
  echo "FAIL: unresolved Frameworks phase should fail validation" >&2
  exit 1
fi
echo "PASS: unresolved Frameworks phase rejected"

python3 - "$ROOT" "$WORK" <<'PY'
from pathlib import Path
import re
import subprocess
import sys

root, work = map(Path, sys.argv[1:])
source = (root / "LocalTranscriber.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
project = work / "LocalTranscriber.xcodeproj/project.pbxproj"
target_match = re.search(
    r"^		([0-9A-F]{24}) /\* LocalTranscriber \*/ = \{\n\t\t\tisa = PBXNativeTarget;",
    source,
    re.MULTILINE,
)
if not target_match:
    raise AssertionError("could not locate app target fixture")
target_id = target_match.group(1)
target_start = source.index("buildPhases = (", target_match.end())
target_end = source.index(");", target_start)
target_phase_refs = source[target_start:target_end]
sources_match = re.search(r"([0-9A-F]{24}) /\* Sources \*/", target_phase_refs)
frameworks_match = re.search(r"([0-9A-F]{24}) /\* Frameworks \*/", target_phase_refs)
if not sources_match or not frameworks_match:
    raise AssertionError("could not locate app target build phase fixture")
sources_id = sources_match.group(1)
frameworks_id = frameworks_match.group(1)
def check_phase_type(phase_id, label, original_isa, isa, should_pass):
    # Keep the ID and target reference intact; only change the referenced object's type.
    definition = f"\t\t{phase_id} /* {label} */ = {{\n\t\t\tisa = {original_isa};"
    if source.count(definition) != 1:
        raise AssertionError(f"could not locate unique {label} phase fixture")
    replacement = definition.replace(f"isa = {original_isa};", f"isa = {isa};")
    project.write_text(source.replace(definition, replacement), encoding="utf-8")
    result = subprocess.run(
        [sys.executable, str(work / "scripts/verify-xcode-project.py")],
        cwd=work,
        capture_output=True,
        text=True,
        check=False,
    )
    if should_pass:
        if result.returncode != 0 or not result.stdout.startswith("OK:"):
            raise AssertionError(f"valid {isa} rejected: {result.stdout}{result.stderr}")
    else:
        expected = (
            f"FAIL: target {target_id} references non-build-phase {phase_id} (isa = {isa})"
        )
        if result.returncode != 1 or expected not in result.stderr:
            raise AssertionError(f"expected {expected!r}: {result.stdout}{result.stderr}")
    print(f"PASS: {label} reference to {isa} {'accepted' if should_pass else 'rejected'}")
for isa in (
    "PBXBuildFile",
    "PBXFileReference",
    "PBXGroup",
    "XCBuildConfiguration",
    "PBXUnknownBuildPhase",
):
    check_phase_type(sources_id, "Sources", "PBXSourcesBuildPhase", isa, False)
# Other real Frameworks phases remain, so the existing Frameworks set comparison
# alone cannot detect that this referenced phase now has a non-phase type.
check_phase_type(frameworks_id, "Frameworks", "PBXFrameworksBuildPhase", "PBXBuildFile", False)
for isa in (
    "PBXAppleScriptBuildPhase",
    "PBXCopyFilesBuildPhase",
    "PBXFrameworksBuildPhase",
    "PBXHeadersBuildPhase",
    "PBXResourcesBuildPhase",
    "PBXRezBuildPhase",
    "PBXShellScriptBuildPhase",
    "PBXSourcesBuildPhase",
):
    check_phase_type(sources_id, "Sources", "PBXSourcesBuildPhase", isa, True)
PY
python3 "$ROOT/scripts/test_verify_xcode_project.py"

# R01: generate_xcodeproj.py を一時コピーで実行し、全ソース・UIターゲット・scheme の整合を検証する。
python3 - "$ROOT" <<'PY'
from pathlib import Path
import shutil
import subprocess
import sys
import tempfile

root = Path(sys.argv[1])
with tempfile.TemporaryDirectory() as tmp:
    work = Path(tmp)
    (work / "scripts").mkdir()
    shutil.copy(root / "scripts/generate_xcodeproj.py", work / "scripts/generate_xcodeproj.py")
    shutil.copy(root / "scripts/verify-xcode-project.py", work / "scripts/verify-xcode-project.py")
    gen = subprocess.run(
        [sys.executable, str(work / "scripts/generate_xcodeproj.py")],
        cwd=work, capture_output=True, text=True, check=False,
    )
    assert gen.returncode == 0, f"generate_xcodeproj.py failed: {gen.stderr}"
    verify = subprocess.run(
        [sys.executable, str(work / "scripts/verify-xcode-project.py")],
        cwd=work, capture_output=True, text=True, check=False,
    )
    assert verify.returncode == 0, f"verify-xcode-project.py failed on generated project: {verify.stderr}"
    pbx = (work / "LocalTranscriber.xcodeproj/project.pbxproj").read_text(encoding="utf-8")
    scheme = (work / "LocalTranscriber.xcodeproj/xcshareddata/xcschemes/LocalTranscriber.xcscheme").read_text(encoding="utf-8")
    for required in (
        "HistoryStore.swift in Sources",
        "SecurityScopedFileAccessTests.swift in Sources",
        "LocalTranscriberUITests.swift in Sources",
        "com.apple.product-type.bundle.ui-testing",
    ):
        assert required in pbx, f"missing from generated pbxproj: {required}"
    for testable in ("LocalTranscriberTests.xctest", "LocalTranscriberUITests.xctest"):
        assert testable in scheme, f"missing testable from generated scheme: {testable}"
    for removed in ("DropURLParser.swift", "ModelResolveProbeTests.swift"):
        assert removed not in pbx, f"removed file still in generated pbxproj: {removed}"
print("PASS: generate_xcodeproj.py preserves all targets, sources, and scheme testables")
PY

NO_MATCH_WORK=$(mktemp -d)
trap 'rm -rf "$WORK" "$NO_MATCH_WORK"' EXIT
mkdir -p "$NO_MATCH_WORK/LocalTranscriber.xcodeproj"
mkdir -p "$NO_MATCH_WORK/scripts"
cp "$ROOT/scripts/set-marketing-version.sh" "$NO_MATCH_WORK/scripts/"
for fixture in \
  'CURRENT_PROJECT_VERSION = 1;' \
  'MARKETING_VERSION=0.1.5;' \
  'MARKETING_VERSION  = 0.1.5;'; do
  printf '%s\n' "$fixture" > "$NO_MATCH_WORK/LocalTranscriber.xcodeproj/project.pbxproj"
  cp "$NO_MATCH_WORK/LocalTranscriber.xcodeproj/project.pbxproj" "$NO_MATCH_WORK/project-before"

  status=0
  (cd "$NO_MATCH_WORK" && bash scripts/set-marketing-version.sh 0.3.0 \
    >stdout 2>stderr) || status=$?
  if [[ "$status" -ne 1 ]]; then
    echo "FAIL: unmatched MARKETING_VERSION should exit 1: $fixture" >&2
    exit 1
  fi
  if ! grep -qF 'No matching MARKETING_VERSION = ...; entry found' "$NO_MATCH_WORK/stderr"; then
    echo "FAIL: unmatched MARKETING_VERSION should report the cause: $fixture" >&2
    exit 1
  fi
  if ! grep -qF 'Failed to update MARKETING_VERSION in LocalTranscriber.xcodeproj/project.pbxproj' "$NO_MATCH_WORK/stderr"; then
    echo "FAIL: unmatched MARKETING_VERSION should report the project path: $fixture" >&2
    exit 1
  fi
  if [[ -s "$NO_MATCH_WORK/stdout" ]]; then
    echo "FAIL: unmatched MARKETING_VERSION should not report success: $fixture" >&2
    exit 1
  fi
  if ! cmp -s "$NO_MATCH_WORK/project-before" "$NO_MATCH_WORK/LocalTranscriber.xcodeproj/project.pbxproj"; then
    echo "FAIL: unmatched MARKETING_VERSION should preserve the project: $fixture" >&2
    exit 1
  fi
done
echo "PASS: missing or unmatched MARKETING_VERSION rejected with diagnostics"
python3 "$ROOT/scripts/test-dmg-gatekeeper-readme.py"

# Release から案内するインストール文書のコード例と後続の手順を確認する。
python3 - "$ROOT/docs/install.md" <<'PY'
import sys
from pathlib import Path

# この文書で使う、行頭の三連バッククォートのフェンスを追跡する。
language = None
code = []
blocks = []
prose = []
for line in Path(sys.argv[1]).read_text(encoding="utf-8").splitlines():
    if language is None:
        if line.startswith("```"):
            language = line[3:].strip()
        else:
            prose.append(line)
    elif line.rstrip() == "```":
        blocks.append((language, "\n".join(code)))
        language = None
        code = []
    else:
        code.append(line)

assert language is None, "install.md: unclosed code fence"
assert ("bash", 'bash "/Volumes/Transnote 1/インストール.command"') in blocks, \
    "install.md: alternate volume command must be in its own bash block"
for heading in (
    "#### 方法 B: 右クリック → 開く（macOS 14まで）",
    "#### 方法 C: システム設定から許可",
    "## インストール（上級者向け: ドラッグ&ドロップ）",
    "## 初回起動",
    "## 更新",
    "## アンインストール",
    "## トラブルシューティング",
    "| 症状 | 対処 |",
):
    assert heading in prose, f"install.md: expected outside code blocks: {heading}"
print("PASS: install.md code fences and subsequent sections")
PY

# 監査台帳に作成者ローカルの絶対パスや一時ディレクトリのリンクが残っていないことを確認する。
python3 - "$ROOT/docs/test-audit.md" <<'PY'
import re
import sys
from pathlib import Path

text = Path(sys.argv[1]).read_text(encoding="utf-8")
assert not re.search(r"/Users/[^\s\)\]`]+", text), "test-audit.md must not contain local /Users/ absolute paths"
assert not re.search(r"\]\(/tmp/[^\)]+\)", text), "test-audit.md must not contain ephemeral /tmp/ markdown links"
print("PASS: test-audit.md contains no local absolute paths or ephemeral /tmp/ links")
PY

# 監査台帳・配布手順の文書内リンク（#見出し）が実在する見出しを指すことを確認する。
python3 - "$ROOT/docs/test-audit.md" "$ROOT/docs/distribution.md" <<'PY'
import re
import sys
from pathlib import Path


def github_slug(heading):
    # GitHub の見出しアンカー: 小文字化し、英数字・空白・ハイフン・下線以外を除いて空白をハイフンにする。
    return re.sub(r"[^\w\- ]", "", heading.strip().lower()).replace(" ", "-")


for path in map(Path, sys.argv[1:]):
    text = path.read_text(encoding="utf-8")
    prose = re.sub(r"(?ms)^```.*?^```", "", text)
    anchors = {github_slug(m) for m in re.findall(r"(?m)^#{1,6} (.+)$", prose)}
    links = re.findall(r"\]\(#([^)]+)\)", prose)
    missing = sorted(set(links) - anchors)
    assert not missing, f"{path.name}: in-document links without matching heading: {missing}"
print("PASS: test-audit.md / distribution.md in-document anchors resolve")
PY

python3 "$ROOT/scripts/test-release-signing.py"
python3 "$ROOT/scripts/test-release-trust-policy.py"
python3 "$ROOT/scripts/test-release-action-security.py"
python3 "$ROOT/scripts/test-release-ref-ancestry.py"
python3 "$ROOT/scripts/test-release-checkout-ref.py"
bash "$ROOT/scripts/test-export-release-app.sh"
python3 "$ROOT/scripts/test-nightly-workflow.py"
python3 "$ROOT/scripts/test-pages-workflow.py"
bash "$ROOT/scripts/test-check-swift-format.sh"

echo "ALL RELEASE SCRIPT TESTS PASSED"
