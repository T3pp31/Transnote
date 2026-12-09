#if DEBUG
    import XCTest

    @testable import LocalTranscriber

    @MainActor
    final class UITestHarnessTests: XCTestCase {
        func testResetIsRejectedWithoutIsolatedDataRoot() {
            XCTAssertFalse(
                UITestHarness.shouldResetState(
                    usesIsolatedDataRoot: false,
                    resetRequested: true,
                    applicationSupportRootName: "LocalTranscriber"
                )
            )
        }

        func testResetIsRejectedWhenRootNameDoesNotMatchIsolatedRoot() {
            XCTAssertFalse(
                UITestHarness.shouldResetState(
                    usesIsolatedDataRoot: true,
                    resetRequested: true,
                    applicationSupportRootName: "LocalTranscriber"
                )
            )
        }

        func testResetIsAllowedOnlyForIsolatedRootWhenRequested() {
            XCTAssertTrue(
                UITestHarness.shouldResetState(
                    usesIsolatedDataRoot: true,
                    resetRequested: true,
                    applicationSupportRootName: AppDirectories.uiTestDataRootDirectoryName
                )
            )
            XCTAssertFalse(
                UITestHarness.shouldResetState(
                    usesIsolatedDataRoot: true,
                    resetRequested: false,
                    applicationSupportRootName: AppDirectories.uiTestDataRootDirectoryName
                )
            )
        }
    }
#endif
