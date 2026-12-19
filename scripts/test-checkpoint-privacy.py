#!/usr/bin/env python3
"""Regression checks for transcription checkpoint privacy wiring."""

from pathlib import Path
import re
import unittest


ROOT = Path(__file__).resolve().parent.parent
APP_SOURCES = {
    path: path.read_text(encoding="utf-8")
    for path in (ROOT / "LocalTranscriber").rglob("*.swift")
}


def read_transcriber_sources():
    # WhisperKitTranscriber は責務別 extension ファイルに分割されているため、
    # actor 全体の内容を1つの論理単位として連結して返す。
    services = ROOT / "LocalTranscriber/Services"
    return "\n".join(
        path.read_text(encoding="utf-8")
        for path in sorted(services.glob("WhisperKitTranscriber*.swift"))
    )


class CheckpointPrivacyTests(unittest.TestCase):
    def test_partial_transcription_text_has_no_checkpoint_writer(self):
        combined = "\n".join(APP_SOURCES.values())
        self.assertNotIn("saveCheckpoint", combined)

        transcriber = read_transcriber_sources()
        self.assertNotIn("JSONSerialization", transcriber)
        self.assertNotIn(".json", transcriber)

        for path, source in APP_SOURCES.items():
            if "transientAudioDirectory" in source:
                self.assertNotIn("JSONSerialization", source, path)
                self.assertNotIn("JSONEncoder", source, path)

    def test_transient_and_legacy_directories_have_distinct_names_and_cleanup(self):
        source = (ROOT / "LocalTranscriber/Infrastructure/AppDirectories.swift").read_text(encoding="utf-8")
        self.assertIn("legacyCheckpointDirectory", source)
        self.assertIn('"Checkpoints"', source)
        self.assertIn("transientAudioDirectory", source)
        self.assertIn('"TemporaryAudio"', source)
        self.assertIn("cleanupLegacyCheckpointData", source)
        self.assertIn("cleanupTransientAudioData", source)

        for path, other_source in APP_SOURCES.items():
            if path.name == "AppDirectories.swift":
                continue
            self.assertNotIn('"Checkpoints"', other_source, path)
            self.assertNotIn('"TemporaryAudio"', other_source, path)

    def test_startup_and_settings_clear_both_legacy_and_transient_data(self):
        startup = (ROOT / "LocalTranscriber/LocalTranscriberApp.swift").read_text(encoding="utf-8")
        self.assertIn("AppDirectories.cleanupLegacyCheckpointData()", startup)
        self.assertIn("AppDirectories.cleanupTransientAudioData()", startup)

        transcriber = read_transcriber_sources()
        # 現行の文字起こしは PCM をメモリで渡し、TemporaryAudio へ chunk M4A を書かない。
        # TemporaryAudio の保持・起動時クリアは旧バージョンの残留データ対応として残す。
        self.assertNotIn("outputDirectory:", transcriber)
        self.assertNotIn("AppDirectories.transientAudioDirectory", transcriber)

        # 設定画面はストレージ管理コンポーネントへ分割済みのため、関連ファイルを連結して走査する。
        settings = "\n".join(
            (ROOT / "LocalTranscriber/Presentation" / name).read_text(encoding="utf-8")
            for name in ("SettingsView.swift", "StorageRow.swift", "StorageSizeState.swift")
        )
        self.assertIn("category: .transientAudio", settings)
        self.assertIn('Button("クリア")', settings)
        self.assertIn("onCleared?()", settings)

        storage = (ROOT / "LocalTranscriber/Infrastructure/AppDirectoriesStorageManager.swift").read_text(encoding="utf-8")
        self.assertIn("AppDirectories.clearDirectory", storage)
        self.assertIn("AppDirectories.transientAudioDirectory", storage)
        self.assertIn("case .transientAudio", storage)


if __name__ == "__main__":
    unittest.main()
