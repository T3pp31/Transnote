#!/usr/bin/env python3
"""Release workflow signing regression tests without macOS or real credentials."""

import itertools
import os
from pathlib import Path
import plistlib
import re
import shlex
import subprocess
import tempfile
import textwrap
import unittest


ROOT = Path(__file__).resolve().parent.parent

# Mirrors split_line() in Apple's security tool so the mock sees the same argv
# that `security -i` would execute for a line read from stdin.
SPLIT_SECURITY_LINE = r"""
import os, sys
args, current, state, quote = [], "", "ws", None
for ch in os.environ["MOCK_SECURITY_LINE"]:
    if state == "ws":
        if ch.isspace():
            continue
        current = ""
        if ch in "\"'":
            quote, state = ch, "quoted"
            continue
        state = "arg"
    if state == "arg":
        if ch == "\\":
            state = "arg_escaped"
        elif ch.isspace():
            args.append(current)
            state = "ws"
        else:
            current += ch
    elif state == "quoted":
        if ch == "\\":
            state = "quoted_escaped"
        elif ch == quote:
            args.append(current)
            state = "ws"
        else:
            current += ch
    elif state == "arg_escaped":
        current += ch
        state = "arg"
    elif state == "quoted_escaped":
        current += ch
        state = "quoted"
if state != "ws":
    args.append(current)
sys.stdout.write("".join(arg + "\0" for arg in args))
"""

MOCKS = """
security() {
  printf '%s\\n' "$*" >> "$MOCK_ARGV_LOG"
  local -a args=("$@")
  if [[ "$1" == -i ]]; then
    local line extra
    [[ $# -eq 1 ]] || exit 5
    IFS= read -r line || exit 5
    ! IFS= read -r extra || exit 5
    args=()
    while IFS= read -r -d '' arg; do
      args+=("$arg")
    done < <(MOCK_SECURITY_LINE="$line" python3 -c "$MOCK_SPLIT_SECURITY_LINE")
  fi
  set -- "${args[@]}"
  local command="$1"
  local keychain="$RUNNER_TEMP/$EXPECTED_KEYCHAIN_NAME"
  printf '%s\\n' "$command" >> "$MOCK_LOG"
  case "$command" in
    create-keychain)
      [[ $# -eq 4 && "$2" == -p && ${#3} -eq 64 && "$3" != "$CERTIFICATE_PASSWORD" &&
         "$4" == "$keychain" ]] || exit 2
      printf '%s' "$3" > "$MOCK_KEYCHAIN_PASSWORD"
      ;;
    unlock-keychain)
      [[ $# -eq 4 && "$2" == -p && "$3" == "$(cat "$MOCK_KEYCHAIN_PASSWORD")" &&
         "$4" == "$keychain" ]] || exit 2
      ;;
    import)
      [[ $# -eq 8 && -f "$2" && "$3" == -k && "$4" == "$keychain" && "$5" == -P &&
         "$6" == "$CERTIFICATE_PASSWORD" && "$7" == -T && "$8" == /usr/bin/codesign ]] || exit 2
      ;;
    set-key-partition-list)
      [[ $# -eq 7 && "$2" == -S && "$3" == apple-tool:,apple:,codesign: &&
         "$4" == -s && "$5" == -k && "$6" == "$(cat "$MOCK_KEYCHAIN_PASSWORD")" &&
         "$7" == "$keychain" ]] || exit 2
      grep -qx import "$MOCK_LOG" || exit 3
      ;;
  esac
  [[ "$command" != "$MOCK_FAIL" ]] || exit 9
}
mock_codesign() {
  grep -qx set-key-partition-list "$MOCK_LOG" || exit 4
  printf 'codesign\\n' >> "$MOCK_LOG"
  if [[ "$1" == -d ]]; then
    printf '<key>com.apple.security.app-sandbox</key><true/>\\n'
  fi
}
"""


def env_values(block, indent):
    # Read only the workflow's single-line env mappings; no YAML dependency needed.
    match = re.search(
        rf"(?m)^{' ' * indent}env:\n((?:{' ' * (indent + 2)}[^\n]+\n)+)", block
    )
    if not match:
        return {}
    return dict(
        line.strip().split(": ", 1)
        for line in match[1].splitlines()
        if not line.lstrip().startswith("#")
    )


def condition_value(expression, **contexts):
    # Only the comparison/conjunction subset used by these gates is supported.
    match = re.fullmatch(r"\$\{\{ (.+) \}\}", expression)
    if not match:
        raise AssertionError(f"Unsupported condition: {expression}")
    results = []
    for term in match[1].split(" && "):
        comparison = re.fullmatch(r"(secrets|env)\.([A-Z_]+) (==|!=) '([^']*)'", term)
        if not comparison:
            raise AssertionError(f"Unsupported condition term: {term}")
        scope, key, operator, expected = comparison.groups()
        equal = contexts[scope].get(key, "") == expected
        results.append(equal if operator == "==" else not equal)
    return all(results)


class ReleaseSecretScopeTests(unittest.TestCase):
    FLAGS = {
        "HAS_SIGNING_SECRETS": (
            "MACOS_CERTIFICATE", "MACOS_CERTIFICATE_PWD", "MACOS_CERTIFICATE_IDENTITY",
        ),
        "HAS_NOTARIZATION_SECRETS": ("APPLE_API_KEY", "APPLE_API_KEY_ID", "APPLE_API_ISSUER"),
    }
    CONSUMERS = {
        "name: Sign app with Developer ID": {
            "CERTIFICATE_BASE64": "MACOS_CERTIFICATE",
            "CERTIFICATE_PASSWORD": "MACOS_CERTIFICATE_PWD",
            "CERTIFICATE_IDENTITY": "MACOS_CERTIFICATE_IDENTITY",
        },
        "name: Notarize app": {
            "APPLE_API_KEY": "APPLE_API_KEY",
            "APPLE_API_KEY_ID": "APPLE_API_KEY_ID",
            "APPLE_API_ISSUER": "APPLE_API_ISSUER",
        },
        "name: Sign DMG with Developer ID": {
            "CERTIFICATE_BASE64": "MACOS_CERTIFICATE",
            "CERTIFICATE_PASSWORD": "MACOS_CERTIFICATE_PWD",
            "CERTIFICATE_IDENTITY": "MACOS_CERTIFICATE_IDENTITY",
        },
        "name: Notarize DMG": {
            "APPLE_API_KEY": "APPLE_API_KEY",
            "APPLE_API_KEY_ID": "APPLE_API_KEY_ID",
            "APPLE_API_ISSUER": "APPLE_API_ISSUER",
        },
    }

    @classmethod
    def setUpClass(cls):
        workflow = (ROOT / ".github/workflows/release.yml").read_text()
        cls.workflow = workflow
        cls.header, *steps = re.split(r"^      - (?=name: |uses: )", workflow, flags=re.MULTILINE)
        cls.steps = {step.splitlines()[0]: step for step in steps}
        cls.job_env = env_values(cls.header, 4)

    def test_secret_consuming_jobs_use_protected_release_environment(self):
        # environment secrets は environment を参照するジョブにしか渡らない。改変 workflow が
        # 別の environment を選べないよう、式ではなく固定名で job 直下に指定する。
        jobs_section = self.workflow.split("\njobs:\n", 1)[1]
        jobs = dict(
            re.findall(r"(?ms)^  ([A-Za-z0-9_-]+):\n(.*?)(?=^  [A-Za-z0-9_-]+:\n|\Z)", jobs_section)
        )
        secret_jobs = {name: body for name, body in jobs.items() if "secrets." in body}
        self.assertEqual(set(secret_jobs), {"release"})
        for name, body in secret_jobs.items():
            with self.subTest(job=name):
                job_header = body.split("\n    steps:\n", 1)[0]
                self.assertEqual(
                    re.findall(r"(?m)^    environment:.*$", job_header), ["    environment: release"]
                )
        self.assertNotRegex(self.workflow, r"(?m)^\s*environment:.*\$\{\{")

    def test_shared_scopes_expose_only_boolean_presence_flags(self):
        remaining = self.header
        for flag, names in self.FLAGS.items():
            expression = "${{ " + " && ".join(f"secrets.{name} != ''" for name in names) + " }}"
            self.assertEqual(self.job_env.get(flag), expression)
            remaining = remaining.replace(f"      {flag}: {expression}\n", "", 1)
        # Also catches secret references in workflow-wide env or other job fields.
        self.assertNotIn("secrets.", remaining)

    def test_raw_secrets_are_only_in_the_consuming_steps_env(self):
        for name in self.CONSUMERS:
            self.assertIn(name, self.steps)
        for name, step in self.steps.items():
            with self.subTest(step=name):
                values = env_values(step, 8)
                remaining = step
                for variable, secret in self.CONSUMERS.get(name, {}).items():
                    expression = "${{ secrets." + secret + " }}"
                    self.assertEqual(values.get(variable), expression)
                    remaining = remaining.replace(f"          {variable}: {expression}\n", "", 1)
                # Includes tests, archive, export, SBOM, DMG and third-party actions.
                self.assertNotIn("secrets.", remaining)

    def test_gates_preserve_unsigned_signed_and_notarized_paths(self):
        gates = []
        for name in self.CONSUMERS:
            match = re.search(r"(?m)^        if: (.+)$", self.steps[name])
            self.assertIsNotNone(match)
            gates.append(match[1])
        for flag in self.FLAGS:
            self.assertIn(flag, self.job_env)
        flags = {flag: self.job_env[flag] for flag in self.FLAGS}
        secret_names = [name for names in self.FLAGS.values() for name in names]
        # All 64 complete/missing/partial configurations, with and without signing success.
        for present in itertools.product((False, True), repeat=len(secret_names)):
            secrets = {
                name: "dummy-value" if exists else ""
                for name, exists in zip(secret_names, present)
            }
            env = {
                flag: str(condition_value(value, secrets=secrets)).lower()
                for flag, value in flags.items()
            }
            can_sign = all(secrets[name] for name in self.FLAGS["HAS_SIGNING_SECRETS"])
            can_notarize = all(secrets[name] for name in self.FLAGS["HAS_NOTARIZATION_SECRETS"])
            for signed in ("", "0", "1"):
                with self.subTest(present=present, signed=signed):
                    env["SIGNED"] = signed
                    self.assertEqual(condition_value(gates[0], env=env), can_sign)
                    self.assertEqual(
                        condition_value(gates[1], env=env), can_notarize and signed == "1"
                    )
                    self.assertEqual(
                        condition_value(gates[2], env=env), can_sign and signed == "1"
                    )
                    self.assertEqual(
                        condition_value(gates[3], env=env), can_notarize and signed == "1"
                    )

    def test_dmg_signing_and_notarization_precede_checksum_and_attestation(self):
        step_names = list(self.steps.keys())
        dmg_index = step_names.index("name: Create DMG")
        sign_dmg_index = step_names.index("name: Sign DMG with Developer ID")
        notarize_dmg_index = step_names.index("name: Notarize DMG")
        checksum_index = step_names.index("name: Compute SHA256 checksums")
        attest_index = step_names.index("name: Attest build provenance")
        self.assertLess(dmg_index, sign_dmg_index)
        self.assertLess(sign_dmg_index, notarize_dmg_index)
        self.assertLess(notarize_dmg_index, checksum_index)
        self.assertLess(checksum_index, attest_index)

    def test_signing_steps_delegate_keychain_setup_to_shared_script(self):
        for name in ("name: Sign app with Developer ID", "name: Sign DMG with Developer ID"):
            with self.subTest(step=name):
                step = self.steps[name]
                self.assertIn("source ./scripts/release-signing-keychain.sh", step)
                self.assertIn("setup_signing_keychain", step)
                self.assertIn("cleanup_signing_keychain", step)
                self.assertNotIn("security create-keychain", step)

    def test_notarize_app_validates_stapler_and_gatekeeper_before_marking_notarized(self):
        step = self.steps["name: Notarize app"]
        staple_pos = step.index('xcrun stapler staple "$APP_PATH"')
        validate_pos = step.index('xcrun stapler validate "$APP_PATH"')
        spctl_pos = step.index('spctl --assess --type execute --verbose=4 "$APP_PATH"')
        env_pos = step.index('echo "NOTARIZED=1" >> "$GITHUB_ENV"')
        self.assertLess(staple_pos, validate_pos)
        self.assertLess(validate_pos, spctl_pos)
        self.assertLess(spctl_pos, env_pos)


NOTARY_MOCKS = r'''
ditto() {
  printf 'ditto %s\n' "$*" >> "$MOCK_LOG"
}
spctl() {
  printf 'spctl %s\n' "$*" >> "$MOCK_LOG"
}
xcrun() {
  printf 'xcrun %s\n' "$*" >> "$MOCK_LOG"
  if [[ "$1" == notarytool ]]; then
    local key_path="" previous=""
    for arg in "$@"; do
      if [[ "$previous" == --key ]]; then
        key_path="$arg"
      fi
      previous="$arg"
    done
    [[ -n "$key_path" && -f "$key_path" ]] || exit 6
    python3 -c 'import os, sys; print(format(os.stat(sys.argv[1]).st_mode & 0o777, "03o"))' "$key_path" > "$MOCK_KEY_MODE"
    cat "$key_path" > "$MOCK_KEY_CONTENT"
    if [[ "${MOCK_FAIL_NOTARY:-0}" == 1 ]]; then
      exit 9
    fi
  fi
}
'''


class ReleaseNotarizationTests(unittest.TestCase):
    SECRET = "-----BEGIN PRIVATE KEY-----\nsecret key material with spaces\n-----END PRIVATE KEY-----"

    @classmethod
    def setUpClass(cls):
        cls.workflow = (ROOT / ".github/workflows/release.yml").read_text()

    def step_script(self, name):
        step = self.workflow.split(f"      - name: {name}\n", 1)[1]
        step = step.split("\n      - name:", 1)[0]
        script = textwrap.dedent(step.split("        run: |\n", 1)[1])
        if "${{" in script:
            raise AssertionError("Unhandled workflow expression in notarization step")
        return script

    def run_step(self, name, fail_notary=False):
        work = tempfile.TemporaryDirectory(prefix="release-notarization-")
        self.addCleanup(work.cleanup)
        root = Path(work.name)
        log = root / "events"
        key_mode = root / "key-mode"
        github_env = root / "github-env"
        versioned_dmg = root / "Transnote-1.0.0.dmg"
        latest_dmg = root / "Transnote.dmg"
        log.write_text("")
        github_env.write_text("")
        versioned_dmg.write_bytes(b"signed dmg bytes")
        env = dict(
            os.environ,
            RUNNER_TEMP=str(root),
            RELEASE_APP_DIR=str(root / "release app"),
            APP_NAME="Transnote",
            APPLE_API_KEY=self.SECRET,
            APPLE_API_KEY_ID="KEYID12345",
            APPLE_API_ISSUER="issuer-id",
            VERSIONED_DMG=str(versioned_dmg),
            LATEST_DMG=str(latest_dmg),
            GITHUB_ENV=str(github_env),
            MOCK_LOG=str(log),
            MOCK_KEY_MODE=str(key_mode),
            MOCK_KEY_CONTENT=str(root / "key-content"),
            MOCK_FAIL_NOTARY="1" if fail_notary else "0",
        )
        result = subprocess.run(
            ["bash", "-c", NOTARY_MOCKS + self.step_script(name)],
            cwd=ROOT,
            env=env,
            capture_output=True,
            text=True,
        )
        return result, root, log, key_mode, github_env, versioned_dmg, latest_dmg

    def notarytool_argv(self, log):
        lines = [line for line in log.read_text().splitlines() if line.startswith("xcrun notarytool submit ")]
        self.assertEqual(len(lines), 1, lines)
        return shlex.split(lines[0])

    def assert_secret_never_exposed(self, result, argv):
        self.assertNotIn("--password", argv)
        self.assertNotIn("--apple-id", argv)
        self.assertNotIn(self.SECRET, " ".join(argv))
        self.assertNotIn(self.SECRET, result.stdout + result.stderr)

    def test_notarization_steps_share_key_file_helper(self):
        helper = (ROOT / "scripts/release-notary-key.sh").read_text()
        self.assertIn("umask 077", helper)
        self.assertIn("printf '%s\\n' \"$APPLE_API_KEY\"", helper)
        for step_name in ("Notarize app", "Notarize DMG"):
            script = self.step_script(step_name)
            self.assertIn("source ./scripts/release-notary-key.sh", script)
            self.assertIn("write_notary_key \"$KEY_PATH\"", script)
            self.assertIn("cleanup_notary_key \"$KEY_PATH\"", script)
            self.assertNotIn("umask 077", script)

    def test_app_notarization_uses_api_key_file_and_cleans_it(self):
        result, root, log, key_mode, github_env, _, _ = self.run_step("Notarize app")
        self.assertEqual(result.returncode, 0, result.stderr)
        argv = self.notarytool_argv(log)
        self.assert_secret_never_exposed(result, argv)
        key_path = Path(argv[argv.index("--key") + 1])
        self.assertEqual(key_path, root / "app-notary-key.p8")
        self.assertEqual(argv[argv.index("--key-id") + 1], "KEYID12345")
        self.assertEqual(argv[argv.index("--issuer") + 1], "issuer-id")
        self.assertEqual(key_mode.read_text().strip(), "600")
        self.assertEqual((root / "key-content").read_text(), self.SECRET + "\n")
        self.assertFalse(key_path.exists())
        self.assertEqual(github_env.read_text(), "NOTARIZED=1\n")

    def test_dmg_notarization_uses_api_key_file_and_cleans_it(self):
        result, root, log, key_mode, _, versioned_dmg, latest_dmg = self.run_step("Notarize DMG")
        self.assertEqual(result.returncode, 0, result.stderr)
        argv = self.notarytool_argv(log)
        self.assert_secret_never_exposed(result, argv)
        key_path = Path(argv[argv.index("--key") + 1])
        self.assertEqual(key_path, root / "dmg-notary-key.p8")
        self.assertEqual(key_mode.read_text().strip(), "600")
        self.assertEqual((root / "key-content").read_text(), self.SECRET + "\n")
        self.assertFalse(key_path.exists())
        self.assertEqual(latest_dmg.read_bytes(), versioned_dmg.read_bytes())

    def test_api_key_file_is_removed_when_notarization_fails(self):
        result, root, log, key_mode, github_env, _, _ = self.run_step("Notarize app", fail_notary=True)
        self.assertEqual(result.returncode, 9, result.stderr)
        argv = self.notarytool_argv(log)
        self.assert_secret_never_exposed(result, argv)
        key_path = Path(argv[argv.index("--key") + 1])
        self.assertEqual((root / "key-content").read_text(), self.SECRET + "\n")
        self.assertFalse(key_path.exists())
        self.assertEqual(github_env.read_text(), "")


class AppEntitlementsTests(unittest.TestCase):
    def test_sandboxed_app_has_app_scoped_bookmark_entitlement(self):
        with (ROOT / "LocalTranscriber/LocalTranscriber.entitlements").open("rb") as source:
            entitlements = plistlib.load(source)

        # relativeTo: nil の .withSecurityScope はアプリスコープを使用する。
        # サンドボックスやユーザー選択ファイルへのアクセスも維持する。
        for key in (
            "com.apple.security.app-sandbox",
            "com.apple.security.files.user-selected.read-write",
            "com.apple.security.files.bookmarks.app-scope",
        ):
            with self.subTest(entitlement=key):
                self.assertIs(entitlements.get(key), True, f"{key} must be boolean true")


class ReleaseSigningTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        workflow = (ROOT / ".github/workflows/release.yml").read_text()
        step = workflow.split("      - name: Sign app with Developer ID\n", 1)[1]
        step = step.split("\n      - name:", 1)[0]
        cls.script = textwrap.dedent(step.split("        run: |\n", 1)[1])
        # Substitute only the runner expressions and absolute executable path;
        # keep the actual workflow's commands and error handling under test.
        for expression, variable in (
            ("env.RELEASE_APP_DIR", "RELEASE_APP_DIR"),
            ("env.APP_NAME", "APP_NAME"),
            ("github.workspace", "GITHUB_WORKSPACE"),
        ):
            cls.script = cls.script.replace("${{ " + expression + " }}", "$" + variable)
        if "${{" in cls.script:
            raise AssertionError("Unhandled workflow expression in signing step")
        cls.script, count = re.subn(
            r"(?m)^/usr/bin/codesign(?= )", "mock_codesign", cls.script
        )
        if count != 3:
            raise AssertionError("Expected signing, verification, and entitlement inspection commands")

    def setUp(self):
        self.work = tempfile.TemporaryDirectory(prefix="release signing ")
        self.addCleanup(self.work.cleanup)
        self.root = Path(self.work.name)
        self.log = self.root / "events"
        self.argv_log = self.root / "security-argv"
        self.keychain_password = self.root / "keychain-password"
        self.github_env = self.root / "github-env"

    def run_step(self, fail_command="", certificate_password="dummy password with spaces"):
        self.log.write_text("")
        self.argv_log.write_text("")
        self.github_env.write_text("")
        env = dict(
            os.environ,
            RUNNER_TEMP=str(self.root),
            EXPECTED_KEYCHAIN_NAME="app-signing.keychain-db",
            CERTIFICATE_BASE64="ZHVtbXk=",  # dummy, not a real certificate
            CERTIFICATE_PASSWORD=certificate_password,
            CERTIFICATE_IDENTITY="Developer ID Application: Test",
            RELEASE_APP_DIR=str(self.root / "release app"),
            APP_NAME="Transnote",
            GITHUB_WORKSPACE=str(ROOT),
            GITHUB_ENV=str(self.github_env),
            MOCK_LOG=str(self.log),
            MOCK_ARGV_LOG=str(self.argv_log),
            MOCK_KEYCHAIN_PASSWORD=str(self.keychain_password),
            MOCK_SPLIT_SECURITY_LINE=SPLIT_SECURITY_LINE,
            MOCK_FAIL=fail_command,
        )
        return subprocess.run(
            ["bash", "-c", MOCKS + self.script], cwd=ROOT, env=env, capture_output=True, text=True
        )

    def test_partition_list_is_set_after_import_and_before_signing(self):
        result = self.run_step()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            self.log.read_text().splitlines(),
            [
                "create-keychain", "set-keychain-settings", "unlock-keychain",
                "import", "set-key-partition-list", "list-keychain",
                "codesign", "codesign", "codesign",
                "delete-keychain",
            ],
        )
        self.assertEqual(self.github_env.read_text(), "SIGNED=1\n")

    def test_certificate_file_is_removed_after_signing(self):
        result = self.run_step()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertFalse((self.root / "certificate.p12").exists())

    def test_keychain_is_destroyed_even_when_signing_fails(self):
        for command in ("import", "set-key-partition-list", "list-keychain"):
            with self.subTest(command=command):
                result = self.run_step(fail_command=command)
                self.assertEqual(result.returncode, 9, result.stderr)
                events = self.log.read_text().splitlines()
                self.assertEqual(events[-1], "delete-keychain")
                self.assertFalse((self.root / "certificate.p12").exists())

    def test_keychain_failures_stop_before_signing(self):
        for command in ("import", "set-key-partition-list"):
            with self.subTest(command=command):
                result = self.run_step(fail_command=command)
                self.assertEqual(result.returncode, 9, result.stderr)
                events = self.log.read_text().splitlines()
                self.assertEqual(events[-2:], [command, "delete-keychain"])
                self.assertNotIn("codesign", events)
                self.assertEqual(self.github_env.read_text(), "")


    def test_passwords_are_passed_via_stdin_not_security_arguments(self):
        password = 'dummy "quoted" pass\\word \'single\' $HOME `x` with spaces'
        result = self.run_step(certificate_password=password)
        self.assertEqual(result.returncode, 0, result.stderr)
        argv = self.argv_log.read_text()
        keychain_password = self.keychain_password.read_text()
        self.assertEqual(len(keychain_password), 64)
        self.assertNotIn(password, argv)
        self.assertNotIn(keychain_password, argv)
        self.assertNotIn(password, result.stdout + result.stderr)
        self.assertNotIn(keychain_password, result.stdout + result.stderr)
        self.assertEqual(argv.splitlines().count("-i"), 4)

    def test_temporary_keychain_password_is_random_per_run(self):
        passwords = set()
        for _ in range(2):
            result = self.run_step()
            self.assertEqual(result.returncode, 0, result.stderr)
            passwords.add(self.keychain_password.read_text())
        self.assertEqual(len(passwords), 2)

    def test_password_with_newline_is_rejected_before_import(self):
        result = self.run_step(certificate_password="dummy\nsecurity-command")
        self.assertNotEqual(result.returncode, 0)
        self.assertIn("must not contain newline", result.stderr)
        events = self.log.read_text().splitlines()
        self.assertNotIn("import", events)
        self.assertNotIn("codesign", events)
        self.assertEqual(events[-1], "delete-keychain")
        self.assertFalse((self.root / "certificate.p12").exists())
        self.assertEqual(self.github_env.read_text(), "")

class ReleaseDMGSigningTests(unittest.TestCase):
    @classmethod
    def setUpClass(cls):
        workflow = (ROOT / ".github/workflows/release.yml").read_text()
        step = workflow.split("      - name: Sign DMG with Developer ID\n", 1)[1]
        step = step.split("\n      - name:", 1)[0]
        cls.script = textwrap.dedent(step.split("        run: |\n", 1)[1])
        if "${{" in cls.script:
            raise AssertionError("Unhandled workflow expression in DMG signing step")
        cls.script, count = re.subn(
            r"(?m)^/usr/bin/codesign(?= )", "mock_codesign", cls.script
        )
        if count != 2:
            raise AssertionError("Expected DMG signing and verification commands")

    def setUp(self):
        self.work = tempfile.TemporaryDirectory(prefix="release dmg signing ")
        self.addCleanup(self.work.cleanup)
        self.root = Path(self.work.name)
        self.log = self.root / "events"
        self.argv_log = self.root / "security-argv"
        self.keychain_password = self.root / "keychain-password"
        self.versioned_dmg = self.root / "Transnote-1.0.0.dmg"
        self.latest_dmg = self.root / "Transnote.dmg"
        self.versioned_dmg.write_bytes(b"signed dmg bytes")

    def run_step(self, fail_command="", certificate_password="dummy password with spaces"):
        self.log.write_text("")
        self.argv_log.write_text("")
        env = dict(
            os.environ,
            RUNNER_TEMP=str(self.root),
            EXPECTED_KEYCHAIN_NAME="dmg-signing.keychain-db",
            CERTIFICATE_BASE64="ZHVtbXk=",
            CERTIFICATE_PASSWORD=certificate_password,
            CERTIFICATE_IDENTITY="Developer ID Application: Test",
            VERSIONED_DMG=str(self.versioned_dmg),
            LATEST_DMG=str(self.latest_dmg),
            MOCK_LOG=str(self.log),
            MOCK_ARGV_LOG=str(self.argv_log),
            MOCK_KEYCHAIN_PASSWORD=str(self.keychain_password),
            MOCK_SPLIT_SECURITY_LINE=SPLIT_SECURITY_LINE,
            MOCK_FAIL=fail_command,
        )
        return subprocess.run(
            ["bash", "-c", MOCKS + self.script], cwd=ROOT, env=env, capture_output=True, text=True
        )

    def test_dmg_signing_verifies_copies_latest_and_cleans_up_keychain(self):
        result = self.run_step()
        self.assertEqual(result.returncode, 0, result.stderr)
        self.assertEqual(
            self.log.read_text().splitlines(),
            [
                "create-keychain", "set-keychain-settings", "unlock-keychain",
                "import", "set-key-partition-list", "list-keychain",
                "codesign", "codesign",
                "delete-keychain",
            ],
        )
        self.assertEqual(self.latest_dmg.read_bytes(), b"signed dmg bytes")
        self.assertFalse((self.root / "dmg-certificate.p12").exists())

    def test_dmg_signing_cleans_up_keychain_on_failure(self):
        result = self.run_step(fail_command="import")
        self.assertEqual(result.returncode, 9, result.stderr)
        events = self.log.read_text().splitlines()
        self.assertEqual(events[-2:], ["import", "delete-keychain"])
        self.assertNotIn("codesign", events)
        self.assertFalse((self.root / "dmg-certificate.p12").exists())


if __name__ == "__main__":
    unittest.main()
