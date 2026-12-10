#!/usr/bin/env python3

import importlib.util
import tempfile
import unittest
from pathlib import Path

MODULE_PATH = Path(__file__).with_name("check-ui-test-contract.py")
SPEC = importlib.util.spec_from_file_location("check_ui_test_contract", MODULE_PATH)
CHECKER = importlib.util.module_from_spec(SPEC)
SPEC.loader.exec_module(CHECKER)


ACCESSIBILITY = r'''
enum AccessibilityID {
    static let emptyState = "main.emptyState"
    static func historyRestoreButton(index: Int) -> String {
        "history.restoreButton.\(index)"
    }
    static func segmentRow(index: Int) -> String {
        "transcript.segmentRow.\(index)"
    }
}
'''

UI_SUPPORT = r'''
enum UITestID {
    static let emptyState = "main.emptyState"
    static func historyRestoreButton(index: Int) -> String {
        "history.restoreButton.\(index)"
    }
    static func segmentRow(index: Int) -> String {
        "transcript.segmentRow.\(index)"
    }
}
enum UITestScenarioName {
    static let transcriptionSuccess = "transcriptionSuccess"
}
enum UITestFixtureText {
    static let firstSegment = "one"
    static let secondSegment = "two"
    static let thirdSegment = "three"
    static let audioFileName = "fixture.wav"
}
'''

HARNESS = r'''
enum UITestHarness {
    enum Scenario: String {
        case transcriptionSuccess
    }
    static let fixtureSegmentsText = [
        "one",
        "two",
        "three",
    ]
    func makeFixtureURL() {
        _ = "fixture.wav"
    }
}
'''


class UITestContractCheckerTests(unittest.TestCase):
    def write_fixture(self, root: Path, accessibility=ACCESSIBILITY, support=UI_SUPPORT, harness=HARNESS):
        (root / "LocalTranscriber/Presentation").mkdir(parents=True)
        (root / "LocalTranscriberUITests").mkdir(parents=True)
        (root / "LocalTranscriber/Presentation/AccessibilityID.swift").write_text(accessibility)
        (root / "LocalTranscriberUITests/UITestSupport.swift").write_text(support)
        (root / "LocalTranscriber/UITestHarness.swift").write_text(harness)

    def test_valid_contract_passes(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.write_fixture(root)

            self.assertEqual(CHECKER.check(root), [])

    def test_accessibility_id_mismatch_is_reported(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.write_fixture(
                root,
                support=UI_SUPPORT.replace('static let emptyState = "main.emptyState"', 'static let emptyState = "wrong.emptyState"'),
            )

            errors = CHECKER.check(root)

            self.assertTrue(any("AccessibilityID.emptyState" in error for error in errors), errors)

    def test_scenario_mismatch_is_reported(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.write_fixture(root, harness=HARNESS.replace("case transcriptionSuccess", "case otherScenario"))

            errors = CHECKER.check(root)

            self.assertTrue(any("UITestScenarioName" in error for error in errors), errors)

    def test_fixture_text_mismatch_is_reported(self):
        with tempfile.TemporaryDirectory() as directory:
            root = Path(directory)
            self.write_fixture(root, harness=HARNESS.replace('"two",', '"changed",'))

            errors = CHECKER.check(root)

            self.assertTrue(any("fixtureSegmentsText" in error for error in errors), errors)


if __name__ == "__main__":
    unittest.main()
