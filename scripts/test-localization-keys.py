#!/usr/bin/env python3
"""Verify that localization keys used by the app sources and Localizable.xcstrings stay in sync.

アプリ本体（LocalTranscriber/ 配下の全 Swift ファイル）からローカライズキーを直接抽出してカタログと突合する。
抽出対象は `NSLocalizedString("…")` の第1引数と、文字列リテラルを `LocalizedStringKey` として受け取る
SwiftUI API（`Text("…")`、`Label("…", …)`、`.accessibilityLabel("…")`、`.help("…")` など）。

- ソースで使うキーには英語訳が必要（カタログ未登録のキーは英語 UI でも日本語のまま表示されるため）。
  既知の未登録キーは KNOWN_MISSING_KEYS に固定し、新たな未登録キーの追加だけを失敗にする。
- カタログのキーはソースから参照されていること。コード側の文言だけを変えてカタログが取り残される
  キーの食い違い（#1033）を、孤立したエントリとして検出する。
- `model.<id>` / `language.<id>` のように id から組み立てる動的キーは、Config/Defaults.plist の
  各 id についてソース言語（ja）と英語の表示名が登録されていること。

補間を含むリテラル（`Text("…\\(value)…")`）や三項演算子で渡すリテラルは抽出対象外。
"""

from pathlib import Path
import json
import plistlib
import re
import unittest


ROOT = Path(__file__).resolve().parent.parent
SOURCE_ROOT = ROOT / "LocalTranscriber"
CATALOG = json.loads((SOURCE_ROOT / "Localizable.xcstrings").read_text(encoding="utf-8"))
DEFAULTS = plistlib.loads((ROOT / "Config/Defaults.plist").read_bytes())

_LITERAL = r'"((?:[^"\\\n]|\\.)*)"'
KEY_PATTERNS = (
    re.compile(r"NSLocalizedString\(\s*" + _LITERAL),
    re.compile(
        r"(?<![\w.])(?:Text|Label|Button|Menu|Toggle|Picker|Section|TextField|SecureField|Link|GroupBox"
        r"|LabeledContent|ProgressView|DisclosureGroup|Stepper|CommandMenu)\(\s*" + _LITERAL
    ),
    re.compile(
        r"\.(?:accessibilityLabel|accessibilityHint|accessibilityValue|help|navigationTitle|alert"
        r"|confirmationDialog)\(\s*" + _LITERAL
    ),
    re.compile(r"\.accessibilityAction\(\s*named:\s*" + _LITERAL),
    # LocalizedStringKey を受け取る SettingsView の helper。helper 経由でもキー抽出を省略しない。
    re.compile(r"(?<![\w.])sectionTitle\(\s*" + _LITERAL),
    re.compile(r"(?<![\w.])checkboxToggle\(\s*title:\s*" + _LITERAL),
    re.compile(r"(?<![\w.])subtitle:\s*" + _LITERAL),
)
JAPANESE = re.compile(r"[぀-ヿ一-鿿]")
SWIFT_ESCAPES = {"n": "\n", "t": "\t", "r": "\r", "0": "\0", '"': '"', "'": "'", "\\": "\\"}

# id から組み立てる動的キーの接頭辞と、id を定義する Config/Defaults.plist のセクション。
DYNAMIC_KEY_FAMILIES = {"model.": "Models", "language.": "Languages"}

# 英語訳が未登録の既知キー（移行期の負債の台帳）。
# 新しい UI 文字列はこの台帳に追加せず、Localizable.xcstrings に英語訳を登録すること。
# 英語訳を登録したキーやソースから消えたキーは、この台帳から削除する（残っているとテストが失敗する）。
KNOWN_MISSING_KEYS = frozenset(
    {
        "OK",
        "VAD（音声区間検出）",
        "おすすめモデル: %@",
        "このモデルを削除",
        "この履歴を復元",
        "この操作は元に戻せません。",
        "アップデートを確認…",
        "アップデートを自動確認",
        "エクスポートメニューの初期表示に使用します。",
        "キャッシュから再開中",
        "クラッシュ復旧",
        "クリア",
        "クリップボードに文字起こし結果全体をコピーします",
        "ストレージ管理",
        "セグメント",
        "セグメント再生モードと編集モードを切り替えます",
        "タイムスタンプ情報がないため、クリック再生は利用できません。編集モードでテキストを修正できます。",
        "ダウンロードしたモデルの整合性検証に失敗しました。配布元のモデル更新にアプリが追従していない可能性があります。アプリの更新を確認してください。",
        "ダウンロードをキャンセル（⌘.）",
        "ファイルを開くダイアログを開きます",
        "モデル「%@」を削除しました",
        "モデルのダウンロードが完了しました。文字起こしを開始できます。",
        "モデルのダウンロードが完了しました。音声ファイルを選択してください。",
        "モデルのダウンロードに必要な空き容量が不足しています。ディスクの空き容量を確認してください。",
        "モデルの読み込みに失敗しました。ツールバーの「モデルをダウンロード」ボタンから再ダウンロードしてください。",
        "モデルや言語の設定を開きます",
        "モデルを削除しますか？",
        "モデルファイルが不正です。ツールバーの「モデルをダウンロード」ボタンから再ダウンロードしてください。",
        "モデルファイルの整合性検証に失敗しました。ツールバーの「モデルをダウンロード」ボタンから再ダウンロードしてください。",
        "停止",
        "全文・ファイル名で検索",
        "処理が完了するまでお待ちください",
        "処理をキャンセルしました。",
        "処理中",
        "初回はモデルのダウンロードが必要です。音声ファイルを選択・ドロップ後、「文字起こしを開始」してください。",
        "初回はモデルのダウンロードが必要です（音声は端末内で処理し、通信はダウンロード時のみ）",
        "別の処理を実行中のため開始できません。",
        "別の文字起こしが実行中のため開始できません。終了を待ってからもう一度お試しください。",
        "削除する",
        "前回の文字起こし途中データが見つかりました。復元しますか？",
        "取り込みをキャンセル",
        "取り込みをキャンセル（⌘.）",
        "各項目を選択した時点で自動保存されます。",
        "形式",
        "復元",
        "整合性検証に失敗した既存モデルを削除できませんでした。設定からモデルを削除して再ダウンロードしてください。",
        "文字起こし",
        "文字起こしをキャンセル",
        "文字起こしをキャンセル（⌘.）",
        "文字起こしをコピー",
        "文字起こし履歴",
        "文字起こし結果を置き換えますか？",
        "文字起こし結果全体をコピー（⌘⇧C）",
        "新しいファイルを選ぶと、現在の文字起こし結果（未保存の編集を含む）は失われます。",
        "既定のエクスポート形式",
        "無音区間の幻聴を抑制します（WhisperKit 対応モデルのみ）",
        "現在表示中の内容は、選択した履歴で置き換えられます。",
        "破棄",
        "結果をすべてコピー",
        "編集",
        "置き換える",
        "表示",
        "表示モード",
        "設定を閉じる",
        "診断情報をコピー",
        "起動時に最新バージョンを確認します",
        "途中結果",
        "選択中のモデルを削除",
        "選択中のモデルファイルを削除します。必要な場合は再ダウンロードが必要です。",
        "音声ファイルをドロップまたは選択して、文字起こしを開始してください",
        "音声ファイルを開く",
        "音声ファイルを開く（⌘O）",
    }
)


def unescape_swift_literal(body):
    """Swift の文字列リテラル本体をカタログのキー表現に変換する。補間を含む場合は None。"""
    if "\\(" in body:
        return None
    result = []
    index = 0
    while index < len(body):
        char = body[index]
        if char != "\\":
            result.append(char)
            index += 1
            continue
        escaped = body[index + 1]
        if escaped == "u":
            close = body.index("}", index)
            result.append(chr(int(body[index + 3 : close], 16)))
            index = close + 1
            continue
        result.append(SWIFT_ESCAPES[escaped])
        index += 2
    return "".join(result)


def extract_keys(source):
    """Swift ソースからローカライズキーを (キー, 行番号) の一覧として抽出する。"""
    keys = []
    for pattern in KEY_PATTERNS:
        for match in pattern.finditer(source):
            key = unescape_swift_literal(match.group(1))
            if key:
                keys.append((key, source.count("\n", 0, match.start()) + 1))
    return keys


def collect_source_keys():
    """LocalTranscriber/ 配下の全 Swift ファイルから、キーごとの使用箇所を集める。"""
    usages = {}
    for path in sorted(SOURCE_ROOT.rglob("*.swift")):
        relative = path.relative_to(ROOT).as_posix()
        for key, line in extract_keys(path.read_text(encoding="utf-8")):
            usages.setdefault(key, []).append(f"{relative}:{line}")
    return usages


def localized_value(key, language):
    entry = CATALOG.get("strings", {}).get(key)
    if entry is None:
        return None
    return entry.get("localizations", {}).get(language, {}).get("stringUnit", {}).get("value")


def english_value(key):
    return localized_value(key, "en")


def has_english_translation(key):
    value = english_value(key)
    if value is None:
        return False
    return not (JAPANESE.search(key) and value == key)


def dynamic_family_ids(prefix):
    return [entry["id"] for entry in DEFAULTS.get(DYNAMIC_KEY_FAMILIES[prefix], [])]


SOURCE_KEYS = collect_source_keys()


class KeyExtractionTests(unittest.TestCase):
    def test_extracts_swiftui_literal_keys_and_ns_localized_string_keys(self):
        source = "\n".join(
            [
                'Label("履歴", systemImage: "clock")',
                '.accessibilityLabel("履歴")',
                'Button("破棄", role: .destructive) {',
                ".help(",
                '    "改行を含む\\nヘルプ"',
                ")",
                'NSLocalizedString("キー", comment: "")',
                'Text(verbatim: "対象外")',
                'Text("\\(value) は対象外")',
                "Text(message)",
                'sectionTitle("セクション")',
                "checkboxToggle(title: \"タイトル\", subtitle: \"説明\", isOn: flag)",
            ]
        )
        self.assertEqual(
            [key for key, _ in extract_keys(source)],
            ["キー", "履歴", "破棄", "履歴", "改行を含む\nヘルプ", "セクション", "タイトル", "説明"],
        )


class LocalizationKeyTests(unittest.TestCase):
    def test_source_keys_have_english_translation(self):
        self.assertTrue(SOURCE_KEYS, "LocalTranscriber/ からローカライズキーを抽出できること")
        for key, locations in sorted(SOURCE_KEYS.items()):
            if key in KNOWN_MISSING_KEYS:
                continue
            with self.subTest(key=key, locations=locations):
                self.assertIsNotNone(
                    english_value(key),
                    "Localizable.xcstrings に英語訳を登録すること（KNOWN_MISSING_KEYS には追加しない）",
                )
                self.assertTrue(has_english_translation(key), "英語訳がキーと同じ日本語のままでないこと")

    def test_known_missing_keys_are_still_used_and_untranslated(self):
        for key in sorted(KNOWN_MISSING_KEYS):
            with self.subTest(key=key):
                self.assertIn(key, SOURCE_KEYS, "ソースから消えたキーは KNOWN_MISSING_KEYS から削除すること")
                self.assertFalse(
                    has_english_translation(key),
                    "英語訳を登録したキーは KNOWN_MISSING_KEYS から削除すること",
                )

    def test_catalog_keys_are_used_by_sources(self):
        for key in CATALOG.get("strings", {}):
            with self.subTest(key=key):
                prefix = next((p for p in DYNAMIC_KEY_FAMILIES if key.startswith(p)), None)
                if prefix is not None:
                    self.assertIn(
                        key[len(prefix) :],
                        dynamic_family_ids(prefix),
                        f"Config/Defaults.plist の {DYNAMIC_KEY_FAMILIES[prefix]} に存在する id のキーであること",
                    )
                    continue
                self.assertIn(
                    key,
                    SOURCE_KEYS,
                    "ソースから参照されていないエントリは、参照側のキーと食い違っていないか確認し、不要なら削除すること",
                )

    def test_dynamic_option_keys_have_source_and_english_names(self):
        sources = "\n".join(path.read_text(encoding="utf-8") for path in SOURCE_ROOT.rglob("*.swift"))
        for prefix, section in DYNAMIC_KEY_FAMILIES.items():
            self.assertIn(f'NSLocalizedString("{prefix}\\(', sources, f"{prefix}<id> のキーを組み立てる実装があること")
            ids = dynamic_family_ids(prefix)
            self.assertTrue(ids, f"Config/Defaults.plist の {section} から id を読み込めること")
            for option_id in ids:
                key = f"{prefix}{option_id}"
                with self.subTest(key=key):
                    self.assertIsNotNone(localized_value(key, "ja"), "ソース言語（ja）の表示名を登録すること")
                    self.assertIsNotNone(english_value(key), "英語の表示名を登録すること")

    def test_drop_error_messages_are_localized(self):
        source = (SOURCE_ROOT / "Presentation/FileDropView.swift").read_text(encoding="utf-8")
        self.assertIsNone(
            re.search(r'dropErrorMessage = "', source),
            "dropErrorMessage には生の文字列リテラルではなく NSLocalizedString を使うこと",
        )


if __name__ == "__main__":
    unittest.main()
