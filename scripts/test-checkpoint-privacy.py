#!/usr/bin/env python3
"""Regression checks for transcription checkpoint privacy wiring."""

from pathlib import Path
import unittest


ROOT = Path(__file__).resolve().parent.parent


class CheckpointPrivacyTests(unittest.TestCase):
    def test_transcription_text_is_not_written_to_checkpoint_files(self):
        source = (ROOT / "LocalTranscriber/Services/WhisperKitTranscriber.swift").read_text(encoding="utf-8")
        self.assertNotIn("saveCheckpoint", source)
        self.assertNotIn('"text": text', source)
        self.assertNotIn('"sourceFileName": job.sourceFileName', source)
        self.assertIn("outputDirectory: URL = AppDirectories.checkpointDirectory", source)

    def test_startup_cleans_transient_checkpoint_directory_before_launch_tasks(self):
        source = (ROOT / "LocalTranscriber/LocalTranscriberApp.swift").read_text(encoding="utf-8")
        cleanup = source.index("AppDirectories.cleanupTransientCheckpointData()")
        background = source.index("Task.detached")
        self.assertLess(cleanup, background)

    def test_settings_expose_checkpoint_and_audio_chunk_clearance(self):
        source = (ROOT / "LocalTranscriber/Presentation/SettingsView.swift").read_text(encoding="utf-8")
        row = source.index('title: "Checkpoints / 一時音声"')
        window = source[row:row + 300]
        self.assertIn("directory: AppDirectories.checkpointDirectory", window)
        self.assertIn("isBusy: isBusy", window)


if __name__ == "__main__":
    unittest.main()
